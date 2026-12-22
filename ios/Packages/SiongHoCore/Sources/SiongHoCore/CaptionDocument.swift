import Foundation

/// Port of the original web editor's tokens.ts and document.ts.
///
/// The atomic unit is one character carrying the timestamp alignment gave
/// it. Timestamps are source data (DECISIONS.md #3): every operation here
/// moves tokens around and never recomputes a token's s/e. A typed
/// character has no source timing, so its s/e are nil.
public struct Token: Codable, Equatable, Hashable, Sendable {
    public var t: String
    public var s: Double?
    public var e: Double?

    public init(t: String, s: Double?, e: Double?) {
        self.t = t
        self.s = s
        self.e = e
    }

    public var isTimed: Bool { s != nil }
}

public struct Line: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var tokens: [Token]

    public init(id: UUID = UUID(), tokens: [Token]) {
        self.id = id
        self.tokens = tokens
    }

    public var text: String { tokens.map(\.t).joined() }
    public var charCount: Int { tokens.count }
}

public struct Block: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var lines: [Line]

    public init(id: UUID = UUID(), lines: [Line]) {
        self.id = id
        self.lines = lines
    }

    public var text: String { lines.map(\.text).joined(separator: "\n") }
}

/// Where the caret should land after a structural edit.
public struct Caret: Equatable, Sendable {
    public var lineID: UUID
    public var tokenIndex: Int
}

public func untimedTokens(_ text: String) -> [Token] {
    text.codePoints.map { Token(t: $0, s: nil, e: nil) }
}

/// Re-tokenize a line after a freeform edit, keeping the exact original
/// token (and timestamp) of every character the edit did not touch:
/// common prefix and suffix first, then a longest-common-subsequence match
/// over the changed middle.
public func retokenize(_ oldTokens: [Token], _ nextText: String) -> [Token] {
    let a = oldTokens.map(\.t)
    let b = nextText.codePoints

    if a == b { return oldTokens }
    if a.isEmpty { return untimedTokens(nextText) }
    if b.isEmpty { return [] }

    let maxPrefix = min(a.count, b.count)
    var prefix = 0
    while prefix < maxPrefix && a[prefix] == b[prefix] { prefix += 1 }

    let maxSuffix = min(a.count - prefix, b.count - prefix)
    var suffix = 0
    while suffix < maxSuffix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

    let head = Array(oldTokens[0..<prefix])
    let tail = Array(oldTokens[(oldTokens.count - suffix)...])
    let midOld = Array(oldTokens[prefix..<(oldTokens.count - suffix)])
    let midNew = Array(b[prefix..<(b.count - suffix)])
    return head + alignMiddle(midOld, midNew) + tail
}

private func alignMiddle(_ oldTokens: [Token], _ nextChars: [String]) -> [Token] {
    let n = oldTokens.count, m = nextChars.count
    if n == 0 { return nextChars.map { Token(t: $0, s: nil, e: nil) } }
    if m == 0 { return [] }
    if n * m > 250_000 { return nextChars.map { Token(t: $0, s: nil, e: nil) } }

    let a = oldTokens.map(\.t)
    var dp = [[UInt32]](repeating: [UInt32](repeating: 0, count: m + 1), count: n + 1)
    for i in stride(from: n - 1, through: 0, by: -1) {
        for j in stride(from: m - 1, through: 0, by: -1) {
            dp[i][j] = a[i] == nextChars[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
        }
    }

    var out: [Token] = []
    var i = 0, j = 0
    while i < n && j < m {
        if a[i] == nextChars[j] {
            out.append(oldTokens[i])
            i += 1
            j += 1
        } else if dp[i + 1][j] >= dp[i][j + 1] {
            i += 1
        } else {
            out.append(Token(t: nextChars[j], s: nil, e: nil))
            j += 1
        }
    }
    while j < m {
        out.append(Token(t: nextChars[j], s: nil, e: nil))
        j += 1
    }
    return out
}

public typealias CaptionDoc = [Block]

public struct EditResult: Sendable {
    public var doc: CaptionDoc
    public var caret: Caret?
}

public enum CaptionEditing {
    /// Pipeline output to an editable document. A line whose timing is
    /// missing or disagrees with its text comes in untimed - no guessing.
    public static func doc(from elements: [ElementJSON]) -> CaptionDoc {
        elements.map { el in
            Block(lines: el.lines.enumerated().map { i, text in
                let chars = el.lineChars.flatMap { i < $0.count ? $0[i] : nil }
                guard let chars, chars.map(\.t).joined() == text else {
                    return Line(tokens: untimedTokens(text))
                }
                return Line(tokens: chars.map { Token(t: $0.t, s: $0.s, e: $0.e) })
            })
        }
    }

    static func find(_ doc: CaptionDoc, _ lineID: UUID) -> (b: Int, l: Int)? {
        for b in doc.indices {
            if let l = doc[b].lines.firstIndex(where: { $0.id == lineID }) { return (b, l) }
        }
        return nil
    }

    public static func line(_ doc: CaptionDoc, _ lineID: UUID) -> Line? {
        find(doc, lineID).map { doc[$0.b].lines[$0.l] }
    }

    /// Replace one line's text, preserving untouched characters' timestamps.
    public static func editText(_ doc: CaptionDoc, lineID: UUID, text: String) -> CaptionDoc {
        guard let at = find(doc, lineID) else { return doc }
        var next = doc
        next[at.b].lines[at.l].tokens = retokenize(doc[at.b].lines[at.l].tokens, text)
        return next
    }

    /// Enter: split a line in two within the same caption.
    public static func splitLine(_ doc: CaptionDoc, lineID: UUID, at tokenIndex: Int) -> EditResult {
        guard let at = find(doc, lineID) else { return EditResult(doc: doc, caret: nil) }
        let line = doc[at.b].lines[at.l]
        let k = max(0, min(tokenIndex, line.tokens.count))
        let head = Line(tokens: Array(line.tokens[..<k]))
        let tail = Line(tokens: Array(line.tokens[k...]))
        var next = doc
        next[at.b].lines.replaceSubrange(at.l...at.l, with: [head, tail])
        return EditResult(doc: next, caret: Caret(lineID: tail.id, tokenIndex: 0))
    }

    /// Backspace at the start of a line: join it to whatever precedes it -
    /// the previous line, or the last line of the previous caption (which
    /// also merges the two captions).
    public static func mergeLineBackwards(_ doc: CaptionDoc, lineID: UUID) -> EditResult {
        guard let at = find(doc, lineID) else { return EditResult(doc: doc, caret: nil) }
        var next = doc
        let line = doc[at.b].lines[at.l]

        if at.l > 0 {
            let prev = doc[at.b].lines[at.l - 1]
            let merged = Line(id: prev.id, tokens: prev.tokens + line.tokens)
            next[at.b].lines.replaceSubrange((at.l - 1)...at.l, with: [merged])
            return EditResult(doc: next, caret: Caret(lineID: merged.id, tokenIndex: prev.tokens.count))
        }
        if at.b == 0 { return EditResult(doc: doc, caret: nil) }

        let prevBlock = doc[at.b - 1]
        let prevLine = prevBlock.lines[prevBlock.lines.count - 1]
        let merged = Line(id: prevLine.id, tokens: prevLine.tokens + line.tokens)
        let mergedBlock = Block(
            id: prevBlock.id,
            lines: Array(prevBlock.lines.dropLast()) + [merged] + Array(doc[at.b].lines.dropFirst()))
        next.replaceSubrange((at.b - 1)...at.b, with: [mergedBlock])
        return EditResult(doc: next, caret: Caret(lineID: merged.id, tokenIndex: prevLine.tokens.count))
    }

    /// Turn the line boundary before `lineIndex` into a caption boundary.
    public static func breakBlock(_ doc: CaptionDoc, blockIndex: Int, lineIndex: Int) -> CaptionDoc {
        guard doc.indices.contains(blockIndex) else { return doc }
        let block = doc[blockIndex]
        guard lineIndex > 0 && lineIndex < block.lines.count else { return doc }
        let head = Block(lines: Array(block.lines[..<lineIndex]))
        let tail = Block(lines: Array(block.lines[lineIndex...]))
        var next = doc
        next.replaceSubrange(blockIndex...blockIndex, with: [head, tail])
        return next
    }

    /// Dissolve a caption boundary: this caption's lines join the one above.
    public static func mergeBlockUp(_ doc: CaptionDoc, blockIndex: Int) -> CaptionDoc {
        guard blockIndex > 0 && blockIndex < doc.count else { return doc }
        var next = doc
        next[blockIndex - 1].lines += doc[blockIndex].lines
        next.remove(at: blockIndex)
        return next
    }

    public static func deleteBlock(_ doc: CaptionDoc, blockIndex: Int) -> CaptionDoc {
        guard doc.indices.contains(blockIndex) else { return doc }
        var next = doc
        next.remove(at: blockIndex)
        return next
    }

    /// Multi-line paste lands as several lines rather than a literal newline.
    public static func explodeNewlines(_ doc: CaptionDoc, lineID: UUID, text: String) -> EditResult {
        guard let at = find(doc, lineID) else { return EditResult(doc: doc, caret: nil) }
        let parts = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newLines = parts.map { Line(tokens: untimedTokens($0)) }
        var next = doc
        next[at.b].lines.replaceSubrange(at.l...at.l, with: newLines)
        let last = newLines[newLines.count - 1]
        return EditResult(doc: next, caret: Caret(lineID: last.id, tokenIndex: last.tokens.count))
    }

    /// A project's list title from what the video says, not the file name.
    public static func deriveTitle(_ doc: CaptionDoc, maxLength: Int = 24) -> String {
        let text = doc.flatMap { $0.lines.map(\.text) }
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        if text.isEmpty { return "" }
        let chars = text.codePoints
        if chars.count <= maxLength { return text }
        return chars.prefix(maxLength).joined().trimmingCharacters(in: .whitespaces) + "…"
    }
}
