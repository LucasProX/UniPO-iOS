import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// Both the plane and Return take this path. A candidate in a marked text
/// range still belongs to the input method, never to the current send intent.
@MainActor final class ChatKeyboard {
    weak var field: UITextView?
    var renderedMention: RoomMentionText?
    func send(text: String, mention: RoomMentionText?, _ action: () -> Void) {
        guard let field, field.window != nil, field.isUserInteractionEnabled, field.markedTextRange == nil,
              renderedMention == mention, field.text == (mention?.prefix ?? "") + text else { return }
        action()
    }
}

struct ChatTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let hint: String
    let keyboard: ChatKeyboard
    let mention: RoomMentionText?
    let removeMention: () -> Void
    let maxLines: Int
    let locked: Bool
    let ready: Bool
    let send: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme

    final class Editor: UITextView, UniChatKeyboardInput {
        let placeholder = UILabel()
        override func layoutSubviews() {
            super.layoutSubviews()
            placeholder.isHidden = hasText
            placeholder.frame = CGRect(x: textContainerInset.left, y: textContainerInset.top,
                width: max(0, bounds.width - textContainerInset.left - textContainerInset.right),
                height: ceil(placeholder.font.lineHeight))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Editor {
        let editor = Editor()
        editor.delegate = context.coordinator
        editor.returnKeyType = .send
        editor.font = .preferredFont(forTextStyle: .body)
        editor.backgroundColor = .clear
        editor.adjustsFontForContentSizeCategory = true
        editor.textContainerInset = UIEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        editor.textContainer.lineFragmentPadding = 0
        editor.showsVerticalScrollIndicator = false
        editor.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        editor.accessibilityIdentifier = "chat.input"
        editor.placeholder.isAccessibilityElement = false
        editor.placeholder.isUserInteractionEnabled = false
        editor.addSubview(editor.placeholder)
        keyboard.field = editor
        keyboard.renderedMention = nil
        return editor
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Editor, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let content = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let line = uiView.font?.lineHeight ?? UIFont.preferredFont(forTextStyle: .body).lineHeight
        let limit = ceil(line * CGFloat(maxLines)) + 20
        return CGSize(width: width, height: max(44, min(limit, ceil(content.height))))
    }

    func updateUIView(_ editor: Editor, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        editor.accessibilityLabel = hint
        editor.placeholder.text = hint
        editor.placeholder.font = .preferredFont(forTextStyle: .body)
        editor.placeholder.textColor = UIColor(UniColor.tertiary)
        editor.isUserInteractionEnabled = enabled
        editor.tintColor = UIColor(UniColor.link)
        let styleChanged = coordinator.type != type || coordinator.scheme != scheme
        if editor.markedTextRange == nil {
            coordinator.render(editor, styleChanged: styleChanged)
        }
        // Never resign and restore in response to a pending network write.
        if focused != editor.isFirstResponder {
            if focused && enabled { editor.becomeFirstResponder() }
            else if !focused { editor.resignFirstResponder() }
        }
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ChatTextView
        var type: DynamicTypeSize?
        var scheme: ColorScheme?
        private var token: RoomMentionText?
        private var applying = false
        private var regular: [NSAttributedString.Key: Any] {
            [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor(UniColor.ink)]
        }

        init(_ parent: ChatTextView) { self.parent = parent }

        func render(_ editor: UITextView, styleChanged: Bool) {
            let newToken = parent.mention
            let display = (newToken?.prefix ?? "") + parent.text
            guard styleChanged || token != newToken || editor.text != display else { return }
            applying = true
            defer { applying = false }
            let old = editor.selectedRange.location
            let cursor = old == NSNotFound ? parent.text.utf16.count : max(0, old - (token?.length ?? 0))
            let attributed = NSMutableAttributedString(string: display, attributes: regular)
            if let newToken {
                attributed.addAttribute(.foregroundColor, value: UIColor(UniColor.shareCount),
                                        range: NSRange(location: 0, length: newToken.length - 1))
            }
            token = newToken
            parent.keyboard.renderedMention = newToken
            scheme = parent.scheme
            type = parent.type
            editor.attributedText = attributed
            let end = editor.isFirstResponder ? min(cursor, parent.text.utf16.count) : parent.text.utf16.count
            editor.selectedRange = NSRange(location: (token?.length ?? 0) + end, length: 0)
            editor.typingAttributes = regular
            editor.invalidateIntrinsicContentSize()
        }

        func textViewDidBeginEditing(_ editor: UITextView) {
            if !parent.focused { parent.focused = true }
        }
        func textViewDidEndEditing(_ editor: UITextView) {
            if parent.focused { parent.focused = false }
        }
        func textView(_ editor: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard parent.enabled, !parent.locked, !applying else { return false }
            if editor.markedTextRange != nil { return true }
            if text == "\n" {
                if parent.ready {
                    parent.keyboard.send(text: parent.text, mention: parent.mention, parent.send)
                }
                return false
            }
            if let token, range.location < token.length {
                guard let next = token.replacingPrefix(in: parent.text, range: range, with: text) else { return false }
                parent.removeMention()
                parent.text = next
                return false
            }
            return true
        }

        func textViewDidChangeSelection(_ editor: UITextView) {
            guard !applying, editor.markedTextRange == nil, let token else { return }
            if editor.selectedRange.length == 0 && editor.selectedRange.location < token.length {
                editor.selectedRange = NSRange(location: token.length, length: 0)
            }
        }

        func textViewDidChange(_ editor: UITextView) {
            editor.setNeedsLayout()
            guard !applying, editor.markedTextRange == nil else { return }
            let display = editor.text ?? ""
            if let token, display.hasPrefix(token.prefix) {
                parent.text = (display as NSString).substring(from: token.length)
            } else {
                if token != nil { parent.removeMention() }
                parent.text = display
            }
            editor.invalidateIntrinsicContentSize()
        }
    }
}
