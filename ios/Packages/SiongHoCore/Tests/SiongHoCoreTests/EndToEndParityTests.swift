import CoreML
import XCTest
@testable import SiongHoCore

/// The whole on-device chain - Core ML alignment, CKIP, line breaking - on
/// the test recordings, against what the original Python pipeline produced
/// for the same audio and text (tools/parity/compare.py writes those to
/// tools/parity/out/).
///
/// Needs the compiled models, which are too big for git:
///   SIONGHO_MODELS=tools/parity/build/app-fp32 swift test --filter EndToEnd
final class EndToEndParityTests: XCTestCase {
    var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func models() throws -> ModelBundle {
        guard let dir = ProcessInfo.processInfo.environment["SIONGHO_MODELS"] else {
            throw XCTSkip("set SIONGHO_MODELS to a folder of compiled models")
        }
        let url = dir.hasPrefix("/") ? URL(fileURLWithPath: dir) : repo.appendingPathComponent(dir)
        return try ModelBundle(directory: url, computeUnits: .cpuOnly)
    }

    func readWAV(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        // Plain 44-byte header from `say --data-format=LEI16@16000`; find "data".
        guard let range = data.range(of: Data("data".utf8)) else { throw XCTSkip("not a WAV") }
        let start = range.upperBound + 4
        return stride(from: start, to: data.count - 1, by: 2).map { i in
            Float(Int16(littleEndian: data[i..<i + 2].withUnsafeBytes { $0.loadUnaligned(as: Int16.self) })) / 32768
        }
    }

    func testTTSRecording() throws {
        try check(name: "tts_meijia")
    }

    func testSlowTTSRecording() throws {
        try check(name: "tts_meijia_slow")
    }

    func check(name: String) throws {
        let bundle = try models()
        let out = repo.appendingPathComponent("tools/parity/out")
        let refURL = out.appendingPathComponent("\(name).transcript.json")
        guard FileManager.default.fileExists(atPath: refURL.path) else {
            throw XCTSkip("run tools/parity/compare.py on \(name) first")
        }
        let reference = try JSONDecoder().decode(Transcript.self, from: Data(contentsOf: refURL))
        let referenceElements = try JSONDecoder().decode(
            [ElementJSON].self, from: Data(contentsOf: out.appendingPathComponent("\(name).elements.json")))

        let audio = try readWAV(repo.appendingPathComponent("tools/parity/fixtures/\(name).wav"))
        let words = try bundle.aligner.align(audio: audio, text: reference.text,
                                             duration: Double(audio.count) / 16000)

        XCTAssertEqual(words.map(\.word), reference.words.map(\.word))
        var diffs: [Double] = []
        for (a, b) in zip(words, reference.words) {
            diffs.append(abs(a.start - b.start))
            diffs.append(abs(a.end - b.end))
        }
        let identical = diffs.filter { $0 < 1e-9 }.count
        let maxDiff = diffs.max() ?? 0
        print("[\(name)] \(identical)/\(diffs.count) timestamps identical, max diff \(maxDiff)s, "
              + "\(diffs.filter { $0 > 0.02 }.count) over 20 ms")
        XCTAssertLessThanOrEqual(maxDiff, 0.1, "a character moved by more than 100 ms")

        // CKIP and line breaking, on the Python transcript so only they vary.
        let elements = try Chunker.chunk(reference, segmenter: bundle.segmenter, tagger: bundle.tagger)
        XCTAssertEqual(elements.map(\.lines), referenceElements.map(\.lines), "different line breaks")
        XCTAssertEqual(elements, referenceElements)
    }
}
