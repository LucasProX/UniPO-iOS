import SwiftUI
import UIKit
import PhotosUI

/// Only an active chat editor can claim the send-button exception.
public protocol UniChatKeyboardInput: AnyObject {}

public extension View {
    /// One recognizer per app window. A presented editor stays in that window
    /// even while the presenting SwiftUI tab is temporarily detached.
    func uniDismissKeyboardFirst() -> some View {
        background { KeyboardAnchor(input: false).allowsHitTesting(false).accessibilityHidden(true) }
    }

    /// Use only for the chat input's inset and its send control.
    func uniKeepsChatKeyboard() -> some View {
        background { KeyboardAnchor(input: true).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

private struct KeyboardAnchor: UIViewRepresentable {
    let input: Bool

    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.input = input
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Marker, context: Context) {}

    final class Marker: UIView {
        var input = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            let tap = window.gestureRecognizers?.compactMap { $0 as? KeyboardTap }.first ?? KeyboardTap.install(in: window)
            if input { tap.regions.add(self) }
        }
    }
}

/// A tap (not a touch-down shield) so lists can still scroll, the keyboard
/// can be dragged away and a long press on a member can insert a mention.
@MainActor private final class KeyboardTap: UITapGestureRecognizer, UIGestureRecognizerDelegate {
    let regions = NSHashTable<UIView>.weakObjects()
    private weak var editor: UIView?
    private var frame: CGRect = .null

    static func install(in window: UIWindow) -> KeyboardTap {
        let tap = KeyboardTap(target: nil, action: nil)
        tap.addTarget(tap, action: #selector(finishEditing))
        tap.delegate = tap
        tap.cancelsTouchesInView = true
        tap.delaysTouchesBegan = true
        tap.delaysTouchesEnded = true
        window.addGestureRecognizer(tap)
        let center = NotificationCenter.default
        for name in [UITextView.textDidBeginEditingNotification, UITextField.textDidBeginEditingNotification] {
            center.addObserver(tap, selector: #selector(editing(_:)), name: name, object: nil)
        }
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillChangeFrameNotification,
                     UIResponder.keyboardDidHideNotification] {
            center.addObserver(tap, selector: #selector(keyboard(_:)), name: name, object: nil)
        }
        return tap
    }

    @objc private func editing(_ note: Notification) {
        if let input = note.object as? UIView, input.window === view { editor = input }
    }

    @objc private func keyboard(_ note: Notification) {
        guard let window = view as? UIWindow else { return }
        if let screen = note.object as? UIScreen, screen !== window.screen { return }
        if note.name == UIResponder.keyboardDidHideNotification { frame = .null }
        else if let value = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
            frame = window.convert(value, from: window.screen.coordinateSpace)
        }
    }

    private func containsEditor(_ hit: UIView?) -> Bool {
        var node = hit
        while let current = node {
            if let field = current as? UITextField, field.isEnabled { return true }
            if let field = current as? UITextView, field.isEditable { return true }
            node = current.superview
        }
        return false
    }

    private func belongsToAnotherPresentation(_ window: UIWindow, editor: UIView) -> Bool {
        var controller = window.rootViewController?.presentedViewController
        while let host = controller {
            if host is UIAlertController || host is PHPickerViewController ||
                host is UIImagePickerController || host is UIDocumentPickerViewController ||
                host is UIActivityViewController { return true }
            // A menu, date drum or permission controller can temporarily sit
            // over a first responder. Only the editor's own surface may consume
            // a tap. Full-screen composing pages still participate normally.
            if let surface = host.viewIfLoaded, surface.window === window,
               !editor.isDescendant(of: surface) { return true }
            controller = host.presentedViewController
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let window = view as? UIWindow, let editor, editor.window === window, editor.isFirstResponder,
              max(frame.intersection(window.bounds).height, window.keyboardLayoutGuide.layoutFrame.height)
                > window.safeAreaInsets.bottom + 1,
              !containsEditor(touch.view), !belongsToAnotherPresentation(window, editor: editor) else { return false }
        if editor is UniChatKeyboardInput {
            let point = touch.location(in: window)
            for region in regions.allObjects where region.window === window && !region.isHidden &&
                    region.bounds.contains(region.convert(point, from: window)) { return false }
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // SwiftUI buttons may use a composite recognizer rather than UIKit's
        // tap class. Let those recognizers wait for this one tap too, while
        // keeping scroll, edge-return and long-press recognition independent.
        guard let window = view, let target = other.view, target !== window,
              target.isDescendant(of: window), editor?.isFirstResponder == true else { return false }
        return !(other is UIPanGestureRecognizer || other is UISwipeGestureRecognizer ||
                 other is UILongPressGestureRecognizer || other is UIPinchGestureRecognizer ||
                 other is UIRotationGestureRecognizer)
    }

    @objc private func finishEditing() {
        guard let editor, editor.isFirstResponder, editor.window === view else { return }
        editor.resignFirstResponder()
    }
}
