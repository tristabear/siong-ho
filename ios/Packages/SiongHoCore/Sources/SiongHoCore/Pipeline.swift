import Foundation

/// The stages of one run, as the web app's progress list showed them.
public enum PipelineStage: String, CaseIterable, Sendable {
    case audio, transcribe, align, glossary, chunk, done

    public var title: String {
        switch self {
        case .audio: return "擷取聲音"
        case .transcribe: return "語音轉文字"
        case .align: return "對齊每個字的時間"
        case .glossary: return "套用詞彙"
        case .chunk: return "斷行分段"
        case .done: return "完成"
        }
    }
}

public struct PipelineProgress: Sendable {
    public var stage: PipelineStage
    /// 0...1 within the stage, when the stage can tell.
    public var fraction: Double?
}

public struct PipelineResult: Sendable {
    public var elements: [ElementJSON]
    public var transcript: Transcript
    public var audio: ExtractedAudio
}

public protocol Transcribing: Sendable {
    func transcribe(audio: URL, prompt: String) async throws -> String
}

extension OpenAITranscriber: Transcribing {}

/// service/jobs.py's _run(), on the phone: extract audio, transcribe with
/// OpenAI, align, apply the glossary, chunk into captions.
public struct Pipeline {
    public let models: ModelBundle
    public let transcriber: Transcribing

    public init(models: ModelBundle, transcriber: Transcribing) {
        self.models = models
        self.transcriber = transcriber
    }

    public func run(
        video: URL,
        workDirectory: URL,
        glossary: [GlossaryEntry],
        maxCharsPerLine: Int = Chunker.defaultMaxCharsPerLine,
        linesPerElement: Int = Chunker.defaultLinesPerElement,
        progress: @escaping @Sendable (PipelineProgress) -> Void
    ) async throws -> PipelineResult {
        // The web pipeline applied the glossary ordered by its wrong term
        // (the database sorted by `source`); keep that order.
        let entries = glossary.sorted { codePointLess($0.wrong, $1.wrong) }

        progress(PipelineProgress(stage: .audio))
        let audio = try await AudioExtractor.extract(from: video, to: workDirectory.appendingPathComponent("audio.m4a"))

        try Task.checkCancellation()
        progress(PipelineProgress(stage: .transcribe))
        let text = try await transcriber.transcribe(audio: audio.fileURL, prompt: Glossary.initialPrompt(entries: entries))

        try Task.checkCancellation()
        progress(PipelineProgress(stage: .align, fraction: 0))
        let aligner = models.aligner
        let words = try await Task.detached(priority: .userInitiated) {
            try aligner.align(audio: audio.samples, text: text, duration: audio.duration) { f in
                progress(PipelineProgress(stage: .align, fraction: f))
            }
        }.value

        try Task.checkCancellation()
        progress(PipelineProgress(stage: .glossary))
        let transcript = Glossary.apply(Transcript(text: text, words: words), entries: entries)

        try Task.checkCancellation()
        progress(PipelineProgress(stage: .chunk))
        let segmenter = models.segmenter, tagger = models.tagger
        let elements = try await Task.detached(priority: .userInitiated) {
            try Chunker.chunk(transcript, segmenter: segmenter, tagger: tagger,
                              maxCharsPerLine: maxCharsPerLine, linesPerElement: linesPerElement)
        }.value

        progress(PipelineProgress(stage: .done))
        return PipelineResult(elements: elements, transcript: transcript, audio: audio)
    }
}
