import Foundation

/// One aligned unit from the alignment stage: for Chinese, one character
/// (or, after a length-changing glossary fix, one replacement term) with
/// the time span forced alignment gave it. Mirrors transcribe.py's
/// `{"word", "start", "end"}`.
public struct TimedWord: Codable, Equatable, Sendable {
    public var word: String
    public var start: Double
    public var end: Double

    public init(word: String, start: Double, end: Double) {
        self.word = word
        self.start = start
        self.end = end
    }
}

/// Mirrors transcribe.py's transcript JSON.
public struct Transcript: Codable, Equatable, Sendable {
    public var language: String
    public var text: String
    public var words: [TimedWord]

    public init(language: String = "zh", text: String, words: [TimedWord]) {
        self.language = language
        self.text = text
        self.words = words
    }
}

/// One character with its source timing, as chunker.py writes it into
/// `line_chars` (`{"t", "s", "e"}`).
public struct CharTiming: Codable, Equatable, Sendable {
    public var t: String
    public var s: Double
    public var e: Double

    public init(t: String, s: Double, e: Double) {
        self.t = t
        self.s = s
        self.e = e
    }
}

/// Mirrors chunker.py's output element.
public struct ElementJSON: Codable, Equatable, Sendable {
    public var lines: [String]
    public var lineChars: [[CharTiming]]?
    public var start: Double?
    public var end: Double?

    enum CodingKeys: String, CodingKey {
        case lines
        case lineChars = "line_chars"
        case start, end
    }

    public init(lines: [String], lineChars: [[CharTiming]]?, start: Double?, end: Double?) {
        self.lines = lines
        self.lineChars = lineChars
        self.start = start
        self.end = end
    }
}
