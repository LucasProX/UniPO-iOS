import SwiftUI
import UIKit

/// Keep routing with SwiftUI. Install the return action only on a destination,
/// never on the root of a tab, standalone writer or document preview.
public struct UniNavigationLink<Destination: View, Label: View>: View {
    private let destination: Destination
    private let label: Label

    public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination()
        self.label = label()
    }

    public init(_ title: String, @ViewBuilder destination: () -> Destination) where Label == Text {
        self.destination = destination()
        self.label = Text(title)
    }

    public var body: some View {
        NavigationLink {
            destination.modifier(UniPushedPage())
        } label: {
            label
        }
    }
}

public extension View {
    @MainActor
    func uniNavigationDestination<Page: View>(isPresented: Binding<Bool>,
                                              @ViewBuilder destination: @escaping () -> Page) -> some View {
        navigationDestination(isPresented: isPresented) {
            destination().modifier(UniPushedPage())
        }
    }

    @MainActor
    func uniNavigationDestination<Item: Hashable, Page: View>(
        item: Binding<Item?>, @ViewBuilder destination: @escaping (Item) -> Page
    ) -> some View {
        navigationDestination(item: item) { value in
            destination(value).modifier(UniPushedPage())
        }
    }

    @MainActor
    func uniNavigationDestination<Item: Hashable, Page: View>(
        for type: Item.Type, @ViewBuilder destination: @escaping (Item) -> Page
    ) -> some View {
        navigationDestination(for: type) { value in
            destination(value).modifier(UniPushedPage())
        }
    }

    /// An editor with unsaved input or an in-flight write supplies its own
    /// cancellation logic. The regular return action and edge pop must agree.
    func uniBackProtected(_ protected: Bool) -> some View {
        modifier(UniExitProtection(protected: protected))
    }
}

private struct UniPageID: EnvironmentKey {
    static var defaultValue: Namespace.ID? { nil }
}

private extension EnvironmentValues {
    var uniPageID: Namespace.ID? {
        get { self[UniPageID.self] }
        set { self[UniPageID.self] = newValue }
    }
}

private struct UniProtectedPages: PreferenceKey {
    static var defaultValue: Set<Namespace.ID> { [] }
    static func reduce(value: inout Set<Namespace.ID>, nextValue: () -> Set<Namespace.ID>) {
        value.formUnion(nextValue())
    }
}

private struct UniExitProtection: ViewModifier {
    @Environment(\.uniPageID) private var page
    let protected: Bool

    func body(content: Content) -> some View {
        content.preference(key: UniProtectedPages.self, value: protected ? Set([page].compactMap { $0 }) : [])
    }
}

private struct UniPushedPage: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Namespace private var page
    @State private var protected = false

    func body(content: Content) -> some View {
        content
            .environment(\.uniPageID, page)
            .onPreferenceChange(UniProtectedPages.self) { pages in
                protected = pages.contains(page)
            }
            .navigationBarBackButtonHidden(true)
            .toolbar {
                if !protected {
                    UniTopItem(placement: .topBarLeading) {
                        UniBarButton(.back) {
                            guard !protected else { return }
                            dismiss()
                        }
                        .accessibilityIdentifier("BackButton")
                    }
                }
            }
            .background {
                UniEdgeReturn(protected: protected)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

public struct UniBarButton: View {
    private let kind: UniBarGlyph.Kind
    private let label: String?
    private let action: () -> Void

    public init(_ kind: UniBarGlyph.Kind, title: String? = nil, action: @escaping () -> Void) {
        self.kind = kind
        self.label = title
        self.action = action
    }

    private var title: String {
        if let label { return label }
        switch kind {
        case .back: return "返回"
        case .close, .mediaClose: return "关闭"
        case .clear: return "清除"
        case .more: return "更多"
        }
    }

    public var body: some View {
        Button(action: action) {
            UniBarGlyph(kind)
                .frame(width: 44, height: 44, alignment: kind == .back ? .leading : .center)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

/// Small round-ended strokes, independent of the system toolbar material.
public struct UniBarGlyph: View {
    public enum Kind { case back, close, clear, mediaClose, more }
    private let kind: Kind
    private let size: CGFloat
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ kind: Kind, size: CGFloat? = nil) {
        self.kind = kind
        self.size = size ?? (kind == .clear ? 17 : kind == .mediaClose ? 36 : 22)
    }

    private func cross(inset: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: inset, y: inset))
            path.addLine(to: CGPoint(x: 22 - inset, y: 22 - inset))
            path.move(to: CGPoint(x: 22 - inset, y: inset))
            path.addLine(to: CGPoint(x: inset, y: 22 - inset))
        }
    }

    public var body: some View {
        let weight: CGFloat = contrast == .increased ? 2.8 : 2.25
        ZStack {
            switch kind {
            case .more:
                HStack(spacing: 3.25) {
                    ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 4, height: 4) }
                }
            case .back:
                Path { path in
                    path.move(to: CGPoint(x: 15, y: 3))
                    path.addLine(to: CGPoint(x: 7.6, y: 10.4))
                    path.addQuadCurve(to: CGPoint(x: 7.6, y: 11.6), control: CGPoint(x: 7, y: 11))
                    path.addLine(to: CGPoint(x: 15, y: 19))
                }
                .stroke(style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
                .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
            case .close:
                cross(inset: 4).stroke(style: StrokeStyle(lineWidth: weight, lineCap: .round))
            case .clear:
                Circle()
                cross(inset: 6.5).stroke(UniColor.surface, style: StrokeStyle(lineWidth: weight, lineCap: .round))
            case .mediaClose:
                Circle().fill(UniColor.artInk.opacity(contrast == .increased ? 1 : 0.76))
                cross(inset: 6.75).stroke(Color.white, style: StrokeStyle(lineWidth: weight * (size > 25 ? 0.60 : 0.92),
                                                                         lineCap: .round))
            }
        }
        .frame(width: 22, height: 22)
        .scaleEffect(size / 22)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Hiding the stock back button can disable UIKit's edge pan. Use the existing
/// interactive transition, scoped to the visible destination. No second pan,
/// global navigation delegate, window lookup or custom pop animation is needed.
private struct UniEdgeReturn: UIViewControllerRepresentable {
    let protected: Bool

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.protected = protected
        return observer
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.protected = protected
        observer.reconcile()
    }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) {
        observer.invalidate()
    }

    final class Observer: UIViewController, UIGestureRecognizerDelegate {
        var protected = false
        private weak var edge: UIGestureRecognizer?
        private weak var original: (any UIGestureRecognizerDelegate)?
        private weak var contentPan: UIGestureRecognizer?
        private var contentWasEnabled = false
        private var originallyEnabled = false
        private var visible = false
        private var retired = false
        private var installQueued = false

        override func loadView() {
            view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            visible = true
            reconcile()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if visible { installIfVisible() }
        }

        func reconcile() {
            guard !retired else { return }
            installIfVisible()
            // SwiftUI can reapply the navigation item after updating the
            // representable (for example, replacing Back with a draft action).
            // Coalesce updates and recheck once after that transaction.
            guard !installQueued else { return }
            installQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.installQueued = false
                self.installIfVisible()
            }
        }

        func invalidate() {
            retired = true
            visible = false
            restore()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            visible = false
            if edge?.state != .began && edge?.state != .changed { restore() }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        private func ownsTopPage(_ stack: UINavigationController) -> Bool {
            guard stack.viewControllers.count > 1, let top = stack.topViewController else { return false }
            var ancestor = parent
            while let current = ancestor {
                if current === top { return true }
                ancestor = current.parent
            }
            guard let loaded = viewIfLoaded, let topView = top.viewIfLoaded else { return false }
            return loaded.isDescendant(of: topView)
        }

        func installIfVisible() {
            guard !retired, visible, viewIfLoaded?.window != nil,
                  let stack = navigationController, ownsTopPage(stack) else { return }

            // These are independent recognizers. A disabled edge recognizer is
            // not a reason to skip protecting the full-width pan (and vice versa).
            if let gesture = stack.interactivePopGestureRecognizer,
               gesture.state != .began, gesture.state != .changed {
                if gesture.delegate !== self {
                    (gesture.delegate as? Observer)?.restore()
                    if edge !== gesture {
                        edge = gesture
                        originallyEnabled = gesture.isEnabled
                    }
                    original = gesture.delegate
                    gesture.delegate = self
                }
                // A toolbar update may replace the delegate. A protected page
                // explicitly suspends recognition as well as vetoing begin.
                if gesture.isEnabled == protected { gesture.isEnabled = !protected }
            }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), protected, let pan = stack.interactiveContentPopGestureRecognizer {
                if contentPan !== pan {
                    resumeContentPan()
                    contentPan = pan
                    contentWasEnabled = pan.isEnabled
                } else if pan.isEnabled {
                    contentWasEnabled = true
                }
                if pan.isEnabled { pan.isEnabled = false }
            } else { resumeContentPan() }
            #endif
        }

        private func resumeContentPan() {
            if let pan = contentPan, contentWasEnabled { pan.isEnabled = true }
            contentPan = nil
            contentWasEnabled = false
        }

        func restore() {
            resumeContentPan()
            if let gesture = edge, gesture.delegate === self {
                gesture.delegate = original
                if gesture.state != .began && gesture.state != .changed {
                    gesture.isEnabled = originallyEnabled
                }
            }
            edge = nil
            original = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard visible, !protected, gestureRecognizer === edge,
                  let stack = navigationController, ownsTopPage(stack),
                  stack.transitionCoordinator == nil, stack.presentedViewController == nil,
                  stack.topViewController?.presentedViewController == nil else { return false }
            return true
        }
    }
}

public extension View {
    /// Editors whose work exists only on this page. The caller owns the
    /// baseline and decides when a write or an export has actually succeeded.
    func uniConfirmEdits(_ changed: Bool, busy: Bool = false, title: String, message: String) -> some View {
        modifier(UniEditExit(changed: changed, busy: busy, title: title, message: message))
    }
}

private struct UniEditExit: ViewModifier {
    let changed: Bool
    let busy: Bool
    let title: String
    let message: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .uniBackProtected(changed || busy)
            .interactiveDismissDisabled(changed || busy)
            .toolbar {
                if changed || busy {
                    UniTopItem(placement: .topBarLeading) {
                        UniBarButton(.back) {
                            guard changed, !busy, phase == .active else { return }
                            asking = true
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("editor.unsaved.back")
                    }
                }
            }
            .uniConfirmationDialog(title, isPresented: $asking, titleVisibility: .visible) {
                Button("放弃修改并返回", role: .destructive) {
                    guard asking, changed, !busy, phase == .active else { return }
                    dismiss()
                }
                Button("继续编辑", role: .cancel) {}
            } message: { Text(message) }
            .onChange(of: changed && !busy) { _, editable in if !editable { asking = false } }
            .onChange(of: phase) { _, next in if next != .active { asking = false } }
            .onDisappear { asking = false }
    }
}
