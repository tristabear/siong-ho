import Foundation

/// One correction: find `wrong`, replace with `right`. An entry with no
/// known misspelling is stored as `wrong == right`, so it still biases the
/// transcription prompt while the find-replace pass is a no-op - the same
/// convention the web app's glossary API used.
public struct GlossaryEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var wrong: String
    public var right: String

    public init(id: UUID = UUID(), wrong: String, right: String) {
        self.id = id
        self.wrong = wrong
        self.right = right
    }

    /// True when the entry only biases the prompt and replaces nothing.
    public var isHintOnly: Bool { wrong == right }
}

/// Port of glossary.py and transcribe.py's prompt building. Entries are an
/// ordered list because glossary.py relies on dict insertion order.
public enum Glossary {
    public static let taiwanBiasPreamble =
        "以下是繁體中文（台灣用語）的逐字稿，請使用台灣慣用詞彙、用字與標點，"
        + "不要使用簡體字或中國大陸用語。"

    /// See MAX_PROMPT_TERMS in transcribe.py: only the prompt is capped,
    /// the find-replace pass still uses every entry.
    public static let maxPromptTerms = 30

    /// transcribe.py's build_initial_prompt().
    public static func initialPrompt(entries: [GlossaryEntry], manualTerms: [String] = []) -> String {
        let manual = Array(Set(manualTerms)).sorted(by: codePointLess)
        let manualSet = Set(manual)
        let fromGlossary = Array(Set(entries.map(\.right)).subtracting(manualSet)).sorted(by: codePointLess)
        let terms = Array((manual + fromGlossary).prefix(maxPromptTerms))
        if terms.isEmpty { return taiwanBiasPreamble }
        return taiwanBiasPreamble + "常見詞彙：" + terms.joined(separator: "、")
    }

    /// glossary.py's apply_glossary().
    public static func apply(_ transcript: Transcript, entries: [GlossaryEntry]) -> Transcript {
        let pairs = dedupedPairs(entries)
        if pairs.isEmpty { return transcript }

        var corrected = transcript
        var text = transcript.text
        for (wrong, right) in pairs where !wrong.isEmpty {
            text = text.replacingOccurrences(of: wrong, with: right, options: .literal)
        }
        corrected.text = text
        corrected.words = applyToWords(transcript.words, pairs: pairs)
        return corrected
    }

    /// A Python dict keeps one value per key, the last one assigned, at the
    /// position the key was first inserted.
    static func dedupedPairs(_ entries: [GlossaryEntry]) -> [(String, String)] {
        var order: [String] = []
        var values: [String: String] = [:]
        for entry in entries {
            if values[entry.wrong] == nil { order.append(entry.wrong) }
            values[entry.wrong] = entry.right
        }
        return order.map { ($0, values[$0]!) }
    }

    static func applyToWords(_ words: [TimedWord], pairs: [(String, String)]) -> [TimedWord] {
        if words.isEmpty || pairs.isEmpty { return words }

        var chars: [(String, Double, Double)] = []
        for entry in words {
            for ch in entry.word.codePoints {
                chars.append((ch, entry.start, entry.end))
            }
        }
        let joined = chars.map(\.0)

        // Longest first, ties kept in insertion order (Python's sort is stable).
        let termsLongestFirst = pairs.enumerated()
            .sorted { a, b in
                let la = a.element.0.codePointCount, lb = b.element.0.codePointCount
                return la != lb ? la > lb : a.offset < b.offset
            }
            .map { ($0.element.0.codePoints, $0.element.1) }

        var spans: [(Int, Int, String)] = []
        var i = 0
        while i < joined.count {
            var matched = false
            for (wrong, right) in termsLongestFirst where !wrong.isEmpty {
                if i + wrong.count <= joined.count, Array(joined[i..<(i + wrong.count)]) == wrong {
                    spans.append((i, i + wrong.count, right))
                    i += wrong.count
                    matched = true
                    break
                }
            }
            if !matched { i += 1 }
        }

        if spans.isEmpty { return words }

        var out: [TimedWord] = []
        var cursor = 0
        for (start, end, right) in spans {
            for idx in cursor..<start {
                out.append(TimedWord(word: chars[idx].0, start: chars[idx].1, end: chars[idx].2))
            }
            let rightChars = right.codePoints
            if end - start == rightChars.count {
                for (offset, ch) in rightChars.enumerated() {
                    out.append(TimedWord(word: ch, start: chars[start + offset].1, end: chars[start + offset].2))
                }
            } else {
                out.append(TimedWord(word: right, start: chars[start].1, end: chars[end - 1].2))
            }
            cursor = end
        }
        for idx in cursor..<chars.count {
            out.append(TimedWord(word: chars[idx].0, start: chars[idx].1, end: chars[idx].2))
        }
        return out
    }
}
