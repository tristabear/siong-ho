import Foundation

/// The text side of ckip_transformers' drivers (nlp/util.py and
/// nlp/driver.py), separated from the model so it can be tested on its own.
/// The model is anything that turns one window of token ids into per-token
/// logits.
public protocol TokenClassifier {
    /// `ids` already include [CLS] and [SEP]. Returns logits for every
    /// position, [CLS] included: `[ids.count][labels]`.
    func logits(ids: [Int32]) throws -> [[Float]]
}

public struct CkipVocabulary: Sendable {
    let ids: [String: Int32]
    public let clsID: Int32
    public let sepID: Int32
    public let unkID: Int32
    /// tokenizer.model_max_length - 2, for [CLS] and [SEP].
    public let maxLength: Int

    public init(tokens: [String], clsID: Int32, sepID: Int32, unkID: Int32, modelMaxLength: Int = 512) {
        var ids: [String: Int32] = [:]
        for (i, t) in tokens.enumerated() where ids[t] == nil {
            ids[t] = Int32(i)
        }
        self.ids = ids
        self.clsID = clsID
        self.sepID = sepID
        self.unkID = unkID
        self.maxLength = modelMaxLength - 2
    }

    /// BertTokenizerFast.convert_tokens_to_ids(): an exact vocabulary
    /// lookup, [UNK] when missing. No lowercasing or normalisation.
    func id(_ token: String) -> Int32 { ids[token] ?? unkID }
}

enum CkipWindows {
    /// _flatten_input_ids() for one sentence with use_delim=False. Each
    /// word's characters become ids; a word that would overflow the
    /// current window starts a new one. index map: (window, position).
    static func flatten(words: [String], vocab: CkipVocabulary) -> (windows: [[Int32]], index: [(Int, Int)?]) {
        var windows: [[Int32]] = []
        var current: [Int32] = []
        var index: [(Int, Int)?] = []
        for word in words {
            let ids = word.codePoints.map(vocab.id)
            if ids.isEmpty {
                index.append(nil)
                continue
            }
            if current.count + ids.count > vocab.maxLength {
                windows.append(current)
                current = []
            }
            index.append((windows.count, current.count))
            current += ids
        }
        if !current.isEmpty { windows.append(current) }
        return (windows, index)
    }

    /// Logits for each window with [CLS] removed, so position p of a window
    /// is logits[window][p] - matching `batch_logits[:, 1:, :]`.
    static func run(_ windows: [[Int32]], vocab: CkipVocabulary, model: TokenClassifier) throws -> [[[Float]]] {
        try windows.map { ids in
            let full = try model.logits(ids: [vocab.clsID] + ids + [vocab.sepID])
            return Array(full.dropFirst())
        }
    }
}

/// CkipWordSegmenter(...)([text]) with its defaults (use_delim=False).
public struct CkipWordSegmenter: WordSegmenting {
    let vocab: CkipVocabulary
    let model: TokenClassifier

    public init(vocab: CkipVocabulary, model: TokenClassifier) {
        self.vocab = vocab
        self.model = model
    }

    public func segment(_ text: String) throws -> [String] {
        let chars = text.codePoints
        let (windows, index) = CkipWindows.flatten(words: chars, vocab: vocab)
        let logits = try CkipWindows.run(windows, vocab: vocab, model: model)

        var out: [String] = []
        var word = ""
        for (ch, at) in zip(chars, index) {
            guard let (w, p) = at else {
                if !word.isEmpty { out.append(word) }
                out.append(ch)
                word = ""
                continue
            }
            let l = logits[w][p]
            if l[0] > l[1] {
                if !word.isEmpty { out.append(word) }
                word = ch
            } else {
                word += ch
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }
}

/// CkipPosTagger(...)([words], use_delim=False), as chunker.py calls it.
public struct CkipPosTagger: PosTagging {
    let vocab: CkipVocabulary
    let model: TokenClassifier
    let labels: [Int: String]

    public init(vocab: CkipVocabulary, model: TokenClassifier, labels: [Int: String]) {
        self.vocab = vocab
        self.model = model
        self.labels = labels
    }

    public func tag(_ words: [String]) throws -> [String] {
        let (windows, index) = CkipWindows.flatten(words: words, vocab: vocab)
        let logits = try CkipWindows.run(windows, vocab: vocab, model: model)
        return zip(words, index).map { word, at in
            guard let (w, p) = at, !isPythonSpaceString(word) else { return "WHITESPACE" }
            return labels[argmax(logits[w][p])] ?? "WHITESPACE"
        }
    }
}

/// Python's str.isspace(): non-empty and every code point whitespace.
func isPythonSpaceString(_ s: String) -> Bool {
    let points = s.codePoints
    return !points.isEmpty && points.allSatisfy(isPythonSpace)
}

/// np.argmax: the first index holding the maximum.
func argmax(_ values: [Float]) -> Int {
    var best = 0
    for i in values.indices where values[i] > values[best] {
        best = i
    }
    return best
}
