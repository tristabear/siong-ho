import SiongHoCore
import SwiftUI
import UIKit

/// One caption line, editable. Port of the web editor's LineRow:
/// - Return splits the line at the caret.
/// - Backspace at the very start joins it to the line before.
/// - While a Chinese input method is composing, nothing is committed, so
///   the candidate window is never disturbed.
/// - Typed characters (no source timing) get a dotted underline.
struct LineField: UIViewRepresentable {
    let line: Line
    let model: EditorModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CaptionTextView {
        let view = CaptionTextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .title3)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.returnKeyType = .default
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: CaptionTextView, context: Context) {
        let c = context.coordinator
        c.line = line
        c.model = model
        view.onDeleteAtStart = { [weak model] in model?.mergeBackwards(lineID: line.id) }

        // Never touch the text while an input method is composing, and only
        // restyle when the text or its timed/untimed marking changed -
        // replacing attributedText moves the caret, so put it back.
        if view.markedTextRange == nil {
            let styled = Self.styled(line, font: view.font)
            if !view.attributedText.isEqual(to: styled) {
                let selection = view.selectedRange
                view.attributedText = styled
                let length = (line.text as NSString).length
                let location = min(selection.location, length)
                view.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
            }
            // New typing never inherits a neighbour's "untimed" underline.
            view.typingAttributes = [
                .font: view.font ?? UIFont.preferredFont(forTextStyle: .title3),
                .foregroundColor: Theme.uiText,
            ]
        }

        if let caret = model.pendingCaret, caret.lineID == line.id {
            DispatchQueue.main.async {
                view.becomeFirstResponder()
                let location = Self.utf16Offset(line.tokens, tokenIndex: caret.tokenIndex)
                view.selectedRange = NSRange(location: location, length: 0)
                if model.pendingCaret == caret { model.pendingCaret = nil }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CaptionTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(size.height, 36))
    }

    static func styled(_ line: Line, font: UIFont?) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let base: [NSAttributedString.Key: Any] = [
            .font: font ?? UIFont.preferredFont(forTextStyle: .title3),
            .foregroundColor: Theme.uiText,
        ]
        for tk in line.tokens {
            var attrs = base
            if !tk.isTimed {
                attrs[.underlineStyle] = NSUnderlineStyle.single.union(.patternDot).rawValue
                attrs[.underlineColor] = Theme.uiWarnText
            }
            out.append(NSAttributedString(string: tk.t, attributes: attrs))
        }
        return out
    }

    /// Tokens are code points; UITextView counts UTF-16 units.
    static func utf16Offset(_ tokens: [Token], tokenIndex: Int) -> Int {
        tokens.prefix(tokenIndex).reduce(0) { $0 + ($1.t as NSString).length }
    }

    static func tokenIndex(_ tokens: [Token], utf16Offset: Int) -> Int {
        var consumed = 0
        for (i, tk) in tokens.enumerated() {
            if consumed >= utf16Offset { return i }
            consumed += (tk.t as NSString).length
        }
        return tokens.count
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var line: Line?
        weak var model: EditorModel?

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard let line, let model else { return true }
            if textView.markedTextRange != nil { return true }

            if text == "\n" {
                model.split(lineID: line.id, at: LineField.tokenIndex(line.tokens, utf16Offset: range.location))
                return false
            }
            if text.contains("\n") || text.contains("\r") {
                let current = (textView.text as NSString).replacingCharacters(in: range, with: text)
                model.pasteMultiline(lineID: line.id, text: current)
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            guard let line, let model, textView.markedTextRange == nil else { return }
            model.changeText(lineID: line.id, to: textView.text)
        }
    }
}

/// UITextView does not tell its delegate about Backspace when there is
/// nothing before the caret; this does.
final class CaptionTextView: UITextView {
    var onDeleteAtStart: (() -> Void)?

    override func deleteBackward() {
        if markedTextRange == nil && selectedRange.location == 0 && selectedRange.length == 0 {
            onDeleteAtStart?()
            return
        }
        super.deleteBackward()
    }
}
