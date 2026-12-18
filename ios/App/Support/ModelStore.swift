import CoreML
import CryptoKit
import Foundation
import SiongHoCore
import UIKit

/// Gets the three models onto the phone. They are about 1.6 GB, so they are
/// downloaded once after install rather than shipped inside the app, then
/// compiled for this device and kept in Application Support.
///
/// The manifest lists every file of the three .mlpackage folders plus the
/// vocabulary files, each with its size and SHA-256.
@MainActor
@Observable
final class ModelStore {
    enum State: Equatable {
        case checking
        case missing
        case downloading(Double)
        case preparing
        case ready
        case failed(String)
    }

    struct Manifest: Decodable {
        struct File: Decodable { let path: String; let url: URL; let size: Int64; let sha256: String }
        let version: Int
        let files: [File]
        var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    }

    /// The published manifest: huggingface.co/tristabear/siong-ho, which
    /// credits the original models and carries their licences.
    static let manifestURL = URL(string: "https://huggingface.co/tristabear/siong-ho/resolve/main/v1/manifest.json")!
    static let version = 1
    static let approximateDownloadMB = 1600
    static let approximateDownloadText = "1.6 GB"

    private(set) var state: State = .checking
    private(set) var bundle: ModelBundle?

    let directory: URL = {
        #if DEBUG
        // Simulator testing: point at compiled models on this Mac.
        if let dir = ProcessInfo.processInfo.environment["SIONGHO_MODELS_DIR"] {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Models/v\(version)", isDirectory: true)
    }()

    static let requiredItems = ["align.mlmodelc", "ws.mlmodelc", "pos.mlmodelc",
                                "align-vocab.json", "ckip-vocab.txt", "ws-meta.json", "pos-meta.json"]

    var isInstalled: Bool {
        Self.requiredItems.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    /// Loads the models if they are installed. Loading takes a few seconds,
    /// so it runs off the main thread.
    /// Which chips run the models. Test builds can override it with
    /// SIONGHO_CKIP_UNITS / SIONGHO_ALIGN_UNITS (cpu, gpu, ane, all).
    nonisolated static func computeUnits() -> (ckip: MLComputeUnits, align: MLComputeUnits) {
        var ckip: MLComputeUnits = .cpuOnly, align: MLComputeUnits = .cpuOnly
        #if targetEnvironment(simulator)
        // The simulator's CPU path garbles the fp16 CKIP models: lines come
        // out missing characters and split mid-word. Its GPU path matches
        // the reference, as the CPU does on a real iPhone.
        ckip = .cpuAndGPU
        #endif
        #if DEBUG
        func parse(_ name: String) -> MLComputeUnits? {
            switch ProcessInfo.processInfo.environment[name] {
            case "cpu": .cpuOnly
            case "gpu": .cpuAndGPU
            case "ane": .cpuAndNeuralEngine
            case "all": .all
            default: nil
            }
        }
        ckip = parse("SIONGHO_CKIP_UNITS") ?? ckip
        align = parse("SIONGHO_ALIGN_UNITS") ?? align
        print("[units] ckip \(ckip.rawValue), align \(align.rawValue)")
        #endif
        return (ckip, align)
    }

    func load() async {
        // Create the folder up front, so the app owns it even when the
        // models arrive some other way (copied on during development).
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard isInstalled else {
            state = .missing
            return
        }
        state = .preparing
        let dir = directory
        let (units, alignUnits) = Self.computeUnits()
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try ModelBundle(directory: dir, computeUnits: units, alignComputeUnits: alignUnits)
            }.value
            bundle = loaded
            state = .ready
            MemoryLog.note("models loaded")
        } catch {
            state = .failed("無法載入模型。請重新下載。")
        }
    }

    func download() async {
        state = .downloading(0)
        // A locked screen suspends the app and stops the download.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        do {
            let (manifestData, _) = try await URLSession.shared.data(from: Self.manifestURL)
            let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)

            let staging = directory.deletingLastPathComponent().appendingPathComponent("staging", isDirectory: true)
            try? FileManager.default.removeItem(at: staging)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

            var done: Int64 = 0
            let total = Double(max(manifest.totalBytes, 1))
            for file in manifest.files {
                // Report bytes as they arrive: the alignment model alone is 1.2 GB.
                let catcher = TaskCatcher()
                let base = done
                let ticker = Task { [weak self] in
                    while !Task.isCancelled {
                        if let task = catcher.task {
                            self?.state = .downloading(Double(base + task.countOfBytesReceived) / total)
                        }
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                }
                defer { ticker.cancel() }
                let (temp, response) = try await URLSession.shared.download(from: file.url, delegate: catcher)
                ticker.cancel()
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                guard try Self.sha256(of: temp) == file.sha256 else { throw URLError(.cannotDecodeContentData) }
                let dest = staging.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: temp, to: dest)
                done += file.size
                state = .downloading(Double(done) / total)
                #if DEBUG
                print("[download] \(file.path) ok, \(Int(Double(done) / total * 100))%")
                #endif
            }

            state = .preparing
            MemoryLog.note("downloaded, compiling")
            let target = directory
            try await Task.detached(priority: .userInitiated) {
                try Self.install(from: staging, to: target)
            }.value
            await load()
        } catch is CancellationError {
            state = .missing
        } catch {
            AppModel.log.error("model download failed: \(String(describing: error), privacy: .public)")
            #if DEBUG
            print("[download] failed: \(error)")
            #endif
            state = .failed("無法下載模型。請檢查網路連線後再試一次。")
        }
    }

    /// Compiles each downloaded .mlpackage for this device and moves
    /// everything into place.
    nonisolated private static func install(from staging: URL, to target: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: target)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for name in ["align", "ws", "pos"] {
            let compiled = try MLModel.compileModel(at: staging.appendingPathComponent("\(name).mlpackage"))
            try fm.moveItem(at: compiled, to: target.appendingPathComponent("\(name).mlmodelc"))
        }
        for name in ["align-vocab.json", "ckip-vocab.txt", "ws-meta.json", "pos-meta.json"] {
            try fm.moveItem(at: staging.appendingPathComponent(name), to: target.appendingPathComponent(name))
        }
        try? fm.removeItem(at: staging)
    }

    func remove() {
        bundle = nil
        try? FileManager.default.removeItem(at: directory)
        state = .missing
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Hands back the download task URLSession creates, so its byte count can
/// be read while the async download is in flight.
private final class TaskCatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _task: URLSessionTask?
    var task: URLSessionTask? { lock.withLock { _task } }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { _task = task }
    }
}
