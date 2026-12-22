import Foundation

/// Port of the web editor's timing.ts. A caption's start/end are read off the
/// first and last characters in it that carry source timing - nothing is
/// averaged or stretched. A caption with no timed characters left is
/// reported as `derived` and only borrows a span from its neighbours at
/// export time.
public struct ResolvedTiming: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var derived: Bool
}

public struct TimingIssue: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case derived, emptySpan, outOfOrder, noText, maybeMisaligned
    }
    public var blockIndex: Int
    public var kind: Kind
}

public enum Timing {
    static let fallbackCueSeconds = 1.5
    static let minCueSeconds = 0.5
    static let suspiciousRunMaxDuration = 0.03
    static let suspiciousRunMinLength = 6

    public static func intrinsic(_ block: Block) -> (start: Double?, end: Double?) {
        var start: Double?
        var end: Double?
        for line in block.lines {
            for tk in line.tokens {
                if let s = tk.s, start == nil { start = s }
                if let e = tk.e { end = e }
            }
        }
        return (start, end)
    }

    public static func resolve(_ doc: CaptionDoc) -> [ResolvedTiming] {
        let own = doc.map(intrinsic)
        return doc.indices.map { i in
            if let s = own[i].start, let e = own[i].end {
                return ResolvedTiming(start: s, end: e, derived: false)
            }
            let prevEnd = (0..<i).reversed().lazy.compactMap { own[$0].end }.first
            let nextStart = ((i + 1)..<doc.count).lazy.compactMap { own[$0].start }.first
            let s = own[i].start ?? prevEnd ?? nextStart.map { max(0, $0 - fallbackCueSeconds) } ?? 0
            let e = own[i].end ?? nextStart ?? s + fallbackCueSeconds
            return ResolvedTiming(start: s, end: max(e, s), derived: true)
        }
    }

    /// Captions containing part of a run of at least 6 consecutive
    /// characters each aligned to 30 ms or less - the signature of the
    /// alignment stage squeezing a phrase. Walks the whole document, since
    /// a run can cross a caption boundary.
    static func suspiciousBlocks(_ doc: CaptionDoc) -> Set<Int> {
        var flagged = Set<Int>()
        var run: [Int] = []
        func flush() {
            if run.count >= suspiciousRunMinLength { flagged.formUnion(run) }
            run = []
        }
        for (b, block) in doc.enumerated() {
            for line in block.lines {
                for tk in line.tokens {
                    if let s = tk.s, let e = tk.e, e - s <= suspiciousRunMaxDuration {
                        run.append(b)
                    } else {
                        flush()
                    }
                }
            }
        }
        flush()
        return flagged
    }

    public static func issues(_ doc: CaptionDoc, _ timings: [ResolvedTiming]) -> [TimingIssue] {
        let suspicious = suspiciousBlocks(doc)
        var out: [TimingIssue] = []
        for (i, block) in doc.enumerated() {
            let t = timings[i]
            if block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(TimingIssue(blockIndex: i, kind: .noText))
                continue
            }
            if t.derived { out.append(TimingIssue(blockIndex: i, kind: .derived)) }
            if t.end <= t.start { out.append(TimingIssue(blockIndex: i, kind: .emptySpan)) }
            if i > 0 && t.start < timings[i - 1].start { out.append(TimingIssue(blockIndex: i, kind: .outOfOrder)) }
            if suspicious.contains(i) { out.append(TimingIssue(blockIndex: i, kind: .maybeMisaligned)) }
        }
        return out
    }

    // MARK: formatting

    static func pad(_ value: Int, _ width: Int) -> String {
        let s = String(value)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }

    /// Milliseconds, rounded like JavaScript's Math.round.
    static func millis(_ seconds: Double) -> Int {
        Int(max(0, (seconds * 1000 + 0.5).rounded(.down)))
    }

    public static func srtTime(_ seconds: Double) -> String {
        let total = millis(seconds)
        let ms = total % 1000, s = (total / 1000) % 60, m = (total / 60000) % 60, h = total / 3_600_000
        return "\(pad(h, 2)):\(pad(m, 2)):\(pad(s, 2)),\(pad(ms, 3))"
    }

    public static func clock(_ seconds: Double) -> String {
        let total = millis(seconds)
        let ms = total % 1000, s = (total / 1000) % 60, m = total / 60000
        return "\(pad(m, 2)):\(pad(s, 2)).\(pad(ms, 3))"
    }

    /// Standard SRT, cues in chronological order, LF line endings, one
    /// trailing newline. The caller adds the UTF-8 byte-order mark when
    /// writing the file (see srtData).
    public static func srt(_ doc: CaptionDoc, _ timings: [ResolvedTiming]) -> String {
        struct Cue { var text: String; var start: Double; var end: Double; var order: Int }
        let cues = doc.enumerated()
            .map { i, block in
                Cue(text: block.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    start: timings[i].start, end: timings[i].end, order: i)
            }
            .filter { !$0.text.isEmpty }
            // Array.prototype.sort is stable; keep original order on ties.
            .sorted { a, b in
                if a.start != b.start { return a.start < b.start }
                if a.end != b.end { return a.end < b.end }
                return a.order < b.order
            }
        return cues.enumerated().map { i, cue in
            let end = cue.end > cue.start ? cue.end : cue.start + minCueSeconds
            return "\(i + 1)\n\(srtTime(cue.start)) --> \(srtTime(end))\n\(cue.text)\n"
        }.joined(separator: "\n")
    }

    /// The SRT file's bytes: UTF-8 with a byte-order mark, so subtitle
    /// tools that don't assume UTF-8 don't misread the Chinese.
    public static func srtData(_ doc: CaptionDoc) -> Data {
        Data([0xEF, 0xBB, 0xBF]) + Data(srt(doc, resolve(doc)).utf8)
    }

    /// Per-character timing sidecar (SRT cannot carry sub-cue timing).
    public static func wordTimingsJSON(_ doc: CaptionDoc) throws -> Data {
        struct CharOut: Encodable {
            let t: String; let s: Double?; let e: Double?
            // Typed characters are written as explicit nulls, as the web
            // editor's export does, rather than omitted.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(t, forKey: .t)
                try c.encode(s, forKey: .s)
                try c.encode(e, forKey: .e)
            }
            enum CodingKeys: String, CodingKey { case t, s, e }
        }
        struct LineOut: Encodable { let text: String; let chars: [CharOut] }
        struct CueOut: Encodable {
            let index: Int; let start: Double; let end: Double
            let derived_timing: Bool; let lines: [LineOut]
        }
        struct Out: Encodable {
            let format = "caption-tool/word-timings@1"
            let units = "seconds"
            let note = "Per-character timing from forced alignment. Characters added while editing have null start/end."
            let cues: [CueOut]
        }
        let timings = resolve(doc)
        let cues = doc.enumerated().map { i, block in
            CueOut(index: i, start: timings[i].start, end: timings[i].end, derived_timing: timings[i].derived,
                   lines: block.lines.map { line in
                       LineOut(text: line.text, chars: line.tokens.map { CharOut(t: $0.t, s: $0.s, e: $0.e) })
                   })
        }.filter { cue in cue.lines.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(Out(cues: cues))
    }
}
