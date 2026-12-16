import Foundation

/// The wav2vec2 model: raw 16 kHz mono samples in, CTC logits out
/// (`[frames][vocabulary]`). Exactly what whisperx feeds it - no
/// normalisation.
public protocol CTCModel {
    func logits(waveform: [Float]) throws -> [[Float]]
}

/// Port of transcribe.py's align_words() and the parts of whisperx.align()
/// it relies on, for Chinese (a language whisperx aligns character by
/// character). Produces one TimedWord per non-whitespace character.
public struct ForcedAligner {
    public static let sampleRate = 16000
    static let minSamples = 400

    let model: CTCModel
    /// Vocabulary keys lowercased, as whisperx builds its dictionary.
    let dictionary: [String: Int]
    let blankID: Int

    public init(model: CTCModel, vocabulary: [String: Int]) {
        self.model = model
        var dict: [String: Int] = [:]
        for (token, id) in vocabulary { dict[token.lowercased()] = id }
        self.dictionary = dict
        // whisperx: the id of '[pad]' or '<pad>', else 0.
        self.blankID = dict["[pad]"] ?? dict["<pad>"] ?? 0
    }

    // MARK: transcribe.py

    public static let maxSegmentSeconds = 45.0
    public static let overlapSeconds = 5.0
    static let sentenceEndChars: Set<String> = Set("。！？!?…\n".codePoints)

    struct Chunk: Equatable {
        var coreStart, coreEnd, extStart, extEnd: Double
        var extText: [String]
        var coreOffset, coreLength: Int
    }

    static func pickCutIndex(_ text: [String], target: Int, searchWindow: Int = 40) -> Int {
        for radius in 0...searchWindow {
            for i in [target + radius, target - radius] where i >= 0 && i < text.count {
                if sentenceEndChars.contains(text[i]) { return i + 1 }
            }
        }
        return target
    }

    static func textCutPoints(_ text: [String], duration: Double) -> [Int] {
        if duration <= maxSegmentSeconds || text.isEmpty { return [0, text.count] }
        let chunkCount = Int((duration / maxSegmentSeconds).rounded(.up))
        var cuts = [0]
        for i in 1..<chunkCount {
            let target = pythonRound(Double(text.count * i) / Double(chunkCount))
            let cut = pickCutIndex(text, target: target)
            cuts.append(min(max(cut, cuts.last! + 1), text.count))
        }
        cuts.append(text.count)
        return cuts
    }

    static func buildChunks(_ text: [String], duration: Double) -> [Chunk] {
        let cuts = textCutPoints(text, duration: duration)
        let n = text.count
        let charsPerSecond = duration != 0 ? Double(n) / duration : 0
        let padChars = pythonRound(overlapSeconds * charsPerSecond)

        var chunks: [Chunk] = []
        for (c1, c2) in zip(cuts, cuts.dropFirst()) where c1 < c2 {
            let isFirst = c1 == 0, isLast = c2 == n
            let coreStart = isFirst ? 0.0 : duration * Double(c1) / Double(n)
            let coreEnd = isLast ? duration : duration * Double(c2) / Double(n)
            let extC1 = isFirst ? c1 : max(0, c1 - padChars)
            let extC2 = isLast ? c2 : min(n, c2 + padChars)
            let extStart = isFirst ? coreStart : max(0.0, coreStart - overlapSeconds)
            let extEnd = isLast ? coreEnd : min(duration, coreEnd + overlapSeconds)
            chunks.append(Chunk(
                coreStart: coreStart, coreEnd: coreEnd, extStart: extStart, extEnd: extEnd,
                extText: Array(text[extC1..<extC2]), coreOffset: c1 - extC1, coreLength: c2 - c1))
        }
        return chunks
    }

    static func fixAnomalies(_ words: inout [TimedWord]) -> Int {
        var anomalies = 0
        var prevEnd = 0.0
        for i in words.indices {
            if words[i].end < words[i].start {
                words[i].end = words[i].start
                anomalies += 1
            }
            if words[i].start < prevEnd {
                words[i].start = prevEnd
                words[i].end = max(words[i].end, words[i].start)
                anomalies += 1
            }
            prevEnd = words[i].end
        }
        return anomalies
    }

    /// transcribe.align_words(). `duration` is the audio's length in
    /// seconds, as ffprobe reports it in the Python pipeline.
    public func align(
        audio: [Float], text: String, duration: Double,
        progress: ((Double) -> Void)? = nil
    ) throws -> [TimedWord] {
        let chars = text.codePoints
        let chunks = Self.buildChunks(chars, duration: duration)
        var words: [TimedWord] = []
        for (k, chunk) in chunks.enumerated() {
            let chunkWords = try alignSegment(
                audio: audio, text: chunk.extText, start: chunk.extStart, end: chunk.extEnd)
            // _map_words_to_positions(): whisperx drops whitespace characters.
            let positions = chunk.extText.indices.filter { !isPythonSpace(chunk.extText[$0]) }
            let lo = chunk.coreOffset, hi = chunk.coreOffset + chunk.coreLength
            for (position, w) in zip(positions, chunkWords) where lo <= position && position < hi {
                words.append(w)
            }
            progress?(Double(k + 1) / Double(chunks.count))
        }
        _ = Self.fixAnomalies(&words)
        return words
    }

    // MARK: whisperx.align(), one segment

    /// One segment through whisperx.align(): the characters it could time,
    /// in order, one per non-whitespace character - or none at all when
    /// whisperx would give up on the segment.
    func alignSegment(audio: [Float], text: [String], start t1: Double, end t2: Double) throws -> [TimedWord] {
        // Leading/trailing whitespace is ignored (str.lstrip/rstrip).
        let numLeading = text.prefix { isPythonSpace($0) }.count
        let numTrailing = numLeading == text.count ? 0 : text.reversed().prefix { isPythonSpace($0) }.count

        var cleanChars: [String] = []
        var cleanIndex: [Int] = []
        for (cdx, ch) in text.enumerated() {
            let lowered = ch.lowercased()
            if cdx < numLeading || cdx > text.count - numTrailing - 1 { continue }
            if dictionary[lowered] != nil || (lowered != " " && lowered != "|") {
                cleanChars.append(lowered)
                cleanIndex.append(cdx)
            }
        }
        if cleanChars.isEmpty { return [] }

        let maxDuration = Double(audio.count) / Double(Self.sampleRate)
        if t1 >= maxDuration { return [] }

        let f1 = Int(t1 * Double(Self.sampleRate))
        let f2 = Int(t2 * Double(Self.sampleRate))
        let lo = min(max(f1, 0), audio.count), hi = min(max(f2, lo), audio.count)
        var segment = Array(audio[lo..<hi])
        if segment.count < Self.minSamples {
            segment += [Float](repeating: 0, count: Self.minSamples - segment.count)
        }

        var emission = Self.logSoftmax(try model.logits(waveform: segment))
        let vocabSize = emission.first?.count ?? 0

        var tokens: [Int]
        if cleanChars.contains(where: { dictionary[$0] == nil }) {
            // A wildcard column: the best non-blank score in each frame.
            for t in emission.indices {
                var best = -Float.infinity
                for v in 0..<vocabSize where v != blankID && emission[t][v] > best {
                    best = emission[t][v]
                }
                emission[t].append(best)
            }
            tokens = cleanChars.map { dictionary[$0] ?? vocabSize }
        } else {
            tokens = cleanChars.map { dictionary[$0]! }
        }

        let trellis = Self.trellis(emission, tokens: tokens, blank: blankID)
        guard let path = Self.backtrack(trellis, emission, tokens: tokens, blank: blankID) else { return [] }
        let segments = Self.mergeRepeats(path)

        let ratio = (t2 - t1) / Double(trellis.count - 1)
        var out: [TimedWord] = []
        for (k, cdx) in cleanIndex.enumerated() where !isPythonSpace(text[cdx]) {
            let seg = segments[k]
            out.append(TimedWord(
                word: text[cdx],
                start: Self.round3(Double(seg.start) * ratio + t1),
                end: Self.round3(Double(seg.end) * ratio + t1)))
        }
        return out
    }

    /// Python's round(x, 3): correctly rounded, like "%.3f".
    static func round3(_ x: Double) -> Double {
        Double(String(format: "%.3f", x))!
    }

    /// torch.log_softmax over the last dimension, in Float32.
    static func logSoftmax(_ logits: [[Float]]) -> [[Float]] {
        logits.map { row in
            let m = row.max() ?? 0
            var sum: Float = 0
            for v in row { sum += expf(v - m) }
            let logSum = logf(sum)
            return row.map { $0 - m - logSum }
        }
    }

    /// whisperx get_trellis(), including its edge-row quirks.
    static func trellis(_ emission: [[Float]], tokens: [Int], blank: Int) -> [[Float]] {
        let frames = emission.count, n = tokens.count
        var tr = [[Float]](repeating: [Float](repeating: 0, count: n + 1), count: frames + 1)
        tr[0][0] = 0
        var acc: Float = 0
        for t in 0..<frames {
            acc += emission[t][blank]
            tr[t + 1][0] = acc
        }
        for j in max(0, n + 1 - n)...n { tr[0][j] = -.infinity }
        for r in max(0, frames + 1 - n)...frames { tr[r][0] = .infinity }

        for t in 0..<frames {
            let stayBase = emission[t][blank]
            for j in 1...n {
                let stay = tr[t][j] + stayBase
                let change = tr[t][j - 1] + emission[t][tokens[j - 1]]
                tr[t + 1][j] = max(stay, change)
            }
        }
        return tr
    }

    struct Point { var tokenIndex: Int; var timeIndex: Int }

    /// whisperx backtrack(). nil when it cannot reach the first token.
    static func backtrack(_ tr: [[Float]], _ emission: [[Float]], tokens: [Int], blank: Int) -> [Point]? {
        var j = tokens.count
        var tStart = 0
        for t in tr.indices where tr[t][j] > tr[tStart][j] { tStart = t }

        var path: [Point] = []
        var t = tStart
        var reachedStart = false
        while t > 0 {
            let stayed = tr[t - 1][j] + emission[t - 1][blank]
            let changed = tr[t - 1][j - 1] + emission[t - 1][tokens[j - 1]]
            path.append(Point(tokenIndex: j - 1, timeIndex: t - 1))
            if changed > stayed {
                j -= 1
                if j == 0 {
                    reachedStart = true
                    break
                }
            }
            t -= 1
        }
        return reachedStart ? path.reversed() : nil
    }

    struct CharSpan { var start: Int; var end: Int }

    /// whisperx merge_repeats(): frame span of each token.
    static func mergeRepeats(_ path: [Point]) -> [CharSpan] {
        var out: [CharSpan] = []
        var i1 = 0
        while i1 < path.count {
            var i2 = i1
            while i2 < path.count && path[i1].tokenIndex == path[i2].tokenIndex { i2 += 1 }
            out.append(CharSpan(start: path[i1].timeIndex, end: path[i2 - 1].timeIndex + 1))
            i1 = i2
        }
        return out
    }
}
