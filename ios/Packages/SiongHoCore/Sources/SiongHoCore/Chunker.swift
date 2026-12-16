import Foundation

/// CKIP word segmentation: text in, words out (joined, they must give back
/// the input exactly).
public protocol WordSegmenting {
    func segment(_ text: String) throws -> [String]
}

/// CKIP part-of-speech tagging: one tag per word.
public protocol PosTagging {
    func tag(_ words: [String]) throws -> [String]
}

public enum ChunkerError: Error, Equatable {
    case segmentationMismatch(got: Int, expected: Int)
}

/// One CKIP word with its timing, as chunker.py's segment dicts.
public struct Segment: Equatable, Sendable {
    public enum Boundary: String, Sendable { case sentence, clause }

    public var text: String
    public var pos: String
    public var start: Double
    public var end: Double
    public var chars: [CharTiming]
    var trailingDuration: Double
    var boundary: Boundary?
}

public enum BreakStrategy: String, Sendable {
    case phraseAndTiming = "phrase_and_timing"
    case charCount = "char_count"
}

/// Port of chunker.py. Every constant and every comparison follows the
/// Python so the same transcript gives the same caption layout.
public enum Chunker {
    public static let defaultMaxCharsPerLine = 6
    public static let defaultLinesPerElement = 2

    static let pauseRatio = 1.5
    static let lengthWeight = 1.0
    static let orphanPenalty = 6.0
    static let pauseBonus = 3.0
    static let sentenceBonus = 16.0
    static let clauseBonus = 7.0
    static let sentenceMarks: Set<String> = Set("。！？!?…".codePoints)

    static func breakCost(_ left: String, _ right: String) -> Double {
        if left == "DE" { return 12.0 }
        if left == "Neu" && right == "Nf" { return 12.0 }
        if left == "D" && right.hasPrefix("V") { return 8.0 }
        if left == "SHI" { return 8.0 }
        if right == "T" { return 8.0 }
        if left == "P" { return 5.0 }
        if left == "Caa" || right == "Caa" { return 4.0 }
        if left == "D" && right == "D" { return 3.0 }
        if right == "DE" { return 2.0 }
        return 0.0
    }

    public static func segmentWords(
        _ transcript: Transcript, segmenter: WordSegmenting, tagger: PosTagging
    ) throws -> [Segment] {
        var chars: [(String, Double, Double)] = []
        for entry in transcript.words {
            for ch in entry.word.codePoints {
                chars.append((ch, entry.start, entry.end))
            }
        }
        let joined = chars.map(\.0).joined()
        if joined.isEmpty { return [] }

        let words = try segmenter.segment(joined)
        let reconstructed = words.joined()
        if reconstructed != joined {
            throw ChunkerError.segmentationMismatch(
                got: reconstructed.codePointCount, expected: joined.codePointCount)
        }
        let tags = try tagger.tag(words)

        var segments: [Segment] = []
        var cursor = 0
        for (text, pos) in zip(words, tags) {
            let n = text.codePointCount
            let segChars = chars[cursor..<(cursor + n)]
            let first = segChars.first!, last = segChars.last!
            segments.append(Segment(
                text: text,
                pos: pos,
                start: first.1,
                end: last.2,
                chars: segChars.map { CharTiming(t: $0.0, s: $0.1, e: $0.2) },
                trailingDuration: last.2 - last.1,
                boundary: nil
            ))
            cursor += n
        }
        return segments
    }

    static func isPunctuation(_ segment: Segment) -> Bool {
        segment.pos.hasSuffix("CATEGORY")
    }

    public static func stripPunctuation(_ segments: [Segment]) -> [Segment] {
        var kept: [Segment] = []
        for segment in segments {
            if !isPunctuation(segment) {
                kept.append(segment)
                continue
            }
            guard var previous = kept.popLast() else { continue }
            previous.end = segment.end
            previous.chars[previous.chars.count - 1].e = segment.end
            let lastChar = previous.chars[previous.chars.count - 1]
            previous.trailingDuration = lastChar.e - lastChar.s
            let strong = segment.text.codePoints.contains { sentenceMarks.contains($0) }
            if strong || previous.boundary == nil {
                previous.boundary = strong ? .sentence : .clause
            }
            kept.append(previous)
        }
        return kept
    }

    static func pauseFlags(_ segments: [Segment]) -> [Bool] {
        let durations = segments.map(\.trailingDuration)
        if durations.isEmpty { return [] }
        // sum() in Python adds left to right from 0.
        var total = 0.0
        for d in durations { total += d }
        let average = total / Double(durations.count)
        return durations.map { $0 >= pauseRatio * average }
    }

    static func packLinesGreedy(_ segments: [Segment], maxCharsPerLine: Int) -> [[Segment]] {
        var lines: [[Segment]] = []
        var current: [Segment] = []
        var currentLen = 0
        for seg in segments {
            let len = seg.text.codePointCount
            if !current.isEmpty && currentLen + len > maxCharsPerLine {
                lines.append(current)
                current = []
                currentLen = 0
            }
            current.append(seg)
            currentLen += len
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    static func packLinesBalanced(_ segments: [Segment], maxCharsPerLine: Int) -> [[Segment]] {
        let n = segments.count
        if n == 0 { return [] }

        let lengths = segments.map { $0.text.codePointCount }
        let pauses = pauseFlags(segments)

        var best = [Double](repeating: .infinity, count: n) + [0.0]
        var choice = [Int](repeating: n, count: n + 1)

        for i in stride(from: n - 1, through: 0, by: -1) {
            var lineLen = 0
            for j in i..<n {
                lineLen += lengths[j]
                if lineLen > maxCharsPerLine && j > i { break }

                let slack = Double(maxCharsPerLine - lineLen)
                var cost = lengthWeight * slack * slack
                if lineLen <= 1 && n > 1 { cost += orphanPenalty }

                if j + 1 < n {
                    cost += breakCost(segments[j].pos, segments[j + 1].pos)
                    if pauses[j] { cost -= pauseBonus }
                    switch segments[j].boundary {
                    case .sentence: cost -= sentenceBonus
                    case .clause: cost -= clauseBonus
                    case nil: break
                    }
                } else {
                    cost = lineLen <= maxCharsPerLine ? 0.0 : cost
                }

                let total = cost + best[j + 1]
                if total < best[i] {
                    best[i] = total
                    choice[i] = j + 1
                }
            }
        }

        var lines: [[Segment]] = []
        var i = 0
        while i < n {
            let j = choice[i]
            lines.append(Array(segments[i..<j]))
            i = j
        }
        return lines
    }

    public static func packLines(
        _ segments: [Segment], maxCharsPerLine: Int, strategy: BreakStrategy
    ) -> [[Segment]] {
        switch strategy {
        case .charCount: return packLinesGreedy(segments, maxCharsPerLine: maxCharsPerLine)
        case .phraseAndTiming: return packLinesBalanced(segments, maxCharsPerLine: maxCharsPerLine)
        }
    }

    public static func packElements(_ lines: [[Segment]], linesPerElement: Int) -> [ElementJSON] {
        stride(from: 0, to: lines.count, by: linesPerElement).map { i in
            let group = Array(lines[i..<min(i + linesPerElement, lines.count)])
            return ElementJSON(
                lines: group.map { line in line.map(\.text).joined() },
                lineChars: group.map { line in line.flatMap(\.chars) },
                start: group.first!.first!.start,
                end: group.last!.last!.end
            )
        }
    }

    public static func chunk(
        _ transcript: Transcript,
        segmenter: WordSegmenting,
        tagger: PosTagging,
        maxCharsPerLine: Int = defaultMaxCharsPerLine,
        linesPerElement: Int = defaultLinesPerElement,
        strategy: BreakStrategy = .phraseAndTiming,
        keepPunctuation: Bool = false
    ) throws -> [ElementJSON] {
        var segments = try segmentWords(transcript, segmenter: segmenter, tagger: tagger)
        if !keepPunctuation { segments = stripPunctuation(segments) }
        let lines = packLines(segments, maxCharsPerLine: maxCharsPerLine, strategy: strategy)
        return packElements(lines, linesPerElement: linesPerElement)
    }
}
