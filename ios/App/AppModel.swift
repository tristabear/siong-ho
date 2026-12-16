import Foundation
import OSLog
import SiongHoCore
import SwiftUI
import UIKit

/// App-wide state: the key, the models, saved projects, the glossary, and
/// the run in progress. Everything is stored on this device; there is no
/// account.
@MainActor
@Observable
final class AppModel {
    let projectStore = ProjectStore.applicationSupport()
    let glossaryStore = GlossaryStore.applicationSupport()
    let models = ModelStore()

    var hasAPIKey = Keychain.apiKey() != nil
    /// Set when the user agrees that audio goes to OpenAI (App Store
    /// guideline 5.1.2: ask before sharing data with a third-party AI).
    var consentedToOpenAI: Bool {
        get { access(keyPath: \.consentedToOpenAI); return UserDefaults.standard.bool(forKey: "openai-consent@1") }
        set { withMutation(keyPath: \.consentedToOpenAI) { UserDefaults.standard.set(newValue, forKey: "openai-consent@1") } }
    }

    var projects: [Project] = []
    var glossary: [GlossaryEntry] = []
    var run: RunState?
    var openProject: EditorModel?
    var error: String?

    struct RunState {
        var fileName: String
        var stage: PipelineStage = .audio
        var fraction: Double?
        var startedAt = Date()
        var task: Task<Void, Never>?
    }

    func start() async {
        projectStore.removeLeftoverWorkFolders()
        projects = projectStore.list()
        glossary = glossaryStore.load()
        #if DEBUG
        // Device testing of the first-run download: SIONGHO_REDOWNLOAD=1
        // removes the models and downloads them again at launch.
        if ProcessInfo.processInfo.environment["SIONGHO_REDOWNLOAD"] != nil {
            models.remove()
            await models.download()
            return
        }
        #endif
        await models.load()
        #if DEBUG
        if ProcessInfo.processInfo.environment["SIONGHO_SKIP_ONBOARDING"] != nil { hasAPIKey = true }
        startTestRunIfRequested()
        #endif
    }

    #if DEBUG
    /// Simulator testing without an OpenAI key: SIONGHO_TEST_VIDEO is
    /// processed at launch, with SIONGHO_TEST_TRANSCRIPT's text standing in
    /// for OpenAI's reply. Every other stage is the real one.
    private func startTestRunIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let video = env["SIONGHO_TEST_VIDEO"], let textPath = env["SIONGHO_TEST_TRANSCRIPT"],
              let text = try? String(contentsOfFile: textPath, encoding: .utf8) else { return }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + (video as NSString).lastPathComponent)
        try? FileManager.default.copyItem(at: URL(fileURLWithPath: video), to: copy)
        testTranscriber = FixedTranscriber(text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        hasAPIKey = true  // skip onboarding; the fixed text stands in for OpenAI
        process(video: copy, fileName: (video as NSString).lastPathComponent)
    }

    private var testTranscriber: Transcribing?

    private struct FixedTranscriber: Transcribing {
        let text: String
        func transcribe(audio: URL, prompt: String) async throws -> String { text }
    }
    #endif

    // MARK: key

    func saveAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard OpenAITranscriber.looksLikeKey(trimmed) else { return }
        Keychain.setAPIKey(trimmed)
        consentedToOpenAI = true
        hasAPIKey = true
    }

    func clearAPIKey() {
        Keychain.deleteAPIKey()
        hasAPIKey = false
    }

    // MARK: runs

    /// Process a video picked from Photos or Files. `video` must be a file
    /// this app owns (copied into its temporary folder).
    func process(video: URL, fileName: String) {
        guard run == nil else { return }
        var transcriber: Transcribing?
        if let key = Keychain.apiKey() { transcriber = OpenAITranscriber(apiKey: key) }
        #if DEBUG
        if let testTranscriber { transcriber = testTranscriber }
        #endif
        guard let bundle = models.bundle, let transcriber else { return }
        error = nil
        let glossary = self.glossary
        let store = projectStore
        let displayName = (fileName as NSString).deletingPathExtension

        run = RunState(fileName: displayName)
        UIApplication.shared.isIdleTimerDisabled = true
        let task = Task { [weak self] in
            var workFolder: URL?
            defer {
                try? FileManager.default.removeItem(at: video)
                Task { @MainActor in UIApplication.shared.isIdleTimerDisabled = false }
            }
            do {
                let folder = try store.makeWorkFolder()
                workFolder = folder
                let pipeline = Pipeline(models: bundle, transcriber: transcriber)
                MemoryLog.note("start")
                let result = try await pipeline.run(video: video, workDirectory: folder, glossary: glossary) { p in
                    MemoryLog.note("\(p.stage) \(Int((p.fraction ?? 0) * 100))%")
                    Task { @MainActor in
                        self?.run?.stage = p.stage
                        self?.run?.fraction = p.fraction
                    }
                }
                let doc = CaptionEditing.doc(from: result.elements)
                let project = Project(name: displayName, fileName: displayName,
                                      maxCharsPerLine: Chunker.defaultMaxCharsPerLine,
                                      doc: doc, transcript: result.transcript)
                try store.create(project, workFolder: folder)
                await MainActor.run {
                    self?.run = nil
                    self?.projects.insert(project, at: 0)
                    self?.open(project)
                }
            } catch {
                let stage = await MainActor.run { self?.run?.stage.title ?? "?" }
                Self.log.error("pipeline failed at \(stage, privacy: .public): \(String(describing: error), privacy: .public)")
                if let folder = workFolder { try? FileManager.default.removeItem(at: folder) }
                var message = Self.message(for: error)
                #if DEBUG
                // Test builds show what actually went wrong.
                if let m = message { message = m + "\n\n［\(stage)］\(String(describing: error))" }
                #endif
                let shown = message
                await MainActor.run {
                    self?.run = nil
                    if let shown { self?.error = shown }
                }
            }
        }
        run?.task = task
    }

    func cancelRun() {
        run?.task?.cancel()
    }

    static let log = Logger(subsystem: "app.siongho.captions", category: "pipeline")

    static func message(for error: Error) -> String? {
        if error is CancellationError { return nil }
        if let e = error as? LocalizedError, let text = e.errorDescription { return text }
        if case ChunkerError.segmentationMismatch = error { return "斷詞結果與原文不符。請再試一次。" }
        return "處理時發生錯誤。請再試一次。"
    }

    // MARK: projects

    func open(_ project: Project) {
        openProject = EditorModel(project: project, store: projectStore) { [weak self] saved in
            guard let self, let i = self.projects.firstIndex(where: { $0.id == saved.id }) else { return }
            self.projects[i] = saved
            self.projects.sort { $0.updatedAt > $1.updatedAt }
        }
    }

    func rename(_ project: Project, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[i].name = trimmed
        try? projectStore.save(projects[i])
    }

    func delete(_ project: Project) {
        try? projectStore.delete(project.id)
        projects.removeAll { $0.id == project.id }
    }

    // MARK: glossary

    func addGlossary(wrong: String, right: String) throws {
        glossary = try glossaryStore.add(wrong: wrong, right: right, to: glossary)
        try glossaryStore.save(glossary)
    }

    func removeGlossary(_ entry: GlossaryEntry) {
        glossary.removeAll { $0.id == entry.id }
        try? glossaryStore.save(glossary)
    }
}
