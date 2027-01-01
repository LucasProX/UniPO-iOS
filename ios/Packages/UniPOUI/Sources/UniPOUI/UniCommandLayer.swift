import SwiftUI
import UIKit

enum UniCommandKind {
    case menu, confirmation, alert, wheel

    var requiresSource: Bool { self == .menu || self == .wheel }

    var identifier: String { self == .menu ? "unipo.menu" : "unipo.dialog" }
}

extension View {
    /// Attach to the source, including toolbar items, rather than a global window.
    /// Keep the source in its original navigation and presentation lifecycle.
    func uniCommandLayer<Panel: View>(_ presented: Binding<Bool>, kind: UniCommandKind,
                                      @ViewBuilder panel: () -> Panel) -> some View {
        modifier(CommandLayer(presented: presented, kind: kind,
                              panel: presented.wrappedValue ? AnyView(panel()) : nil))
    }
}

private struct CommandLayer: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.isEnabled) private var enabled
    @Environment(\.uniMenuViewer) private var viewer
    @State private var openedFor: String?
    @State private var visible = true
    @Binding var presented: Bool
    let kind: UniCommandKind
    let panel: AnyView?

    func body(content: Content) -> some View {
        content
            .background {
                if visible, presented, let panel, openedFor == viewer,
                   phase == .active, enabled || !kind.requiresSource {
                    CommandSource(kind: kind, panel: panel, finish: finish)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { visible = true }
            .onChange(of: presented, initial: true) { _, now in
                if !now { openedFor = nil }
                else if let openedFor, openedFor != viewer { cancel() }
                else { openedFor = viewer }
            }
            .onChange(of: viewer) { _, now in
                if let openedFor, now != openedFor { cancel() }
            }
            .onChange(of: enabled) { _, now in if !now, kind.requiresSource { cancel() } }
            .onChange(of: phase) { _, now in if now != .active, kind.requiresSource { cancel() } }
            .onDisappear {
                visible = false
                if kind.requiresSource { cancel() }
            }
    }

    private func finish(_ action: (() -> Void)?) {
        guard visible, presented, phase == .active, openedFor == viewer else { return }
        // A dialog's Binding setter may release the target used by its action.
        // A menu, in contrast, must close before the next route is opened.
        if kind.requiresSource {
            cancel()
            if enabled { action?() }
        } else {
            action?()
            cancel()
        }
    }

    private func cancel() {
        openedFor = nil
        if presented { presented = false }
    }
}

private struct CommandSource: UIViewRepresentable {
    let kind: UniCommandKind
    let panel: AnyView
    let finish: ((() -> Void)?) -> Void

    func makeUIView(context: Context) -> Source {
        let source = Source()
        source.isUserInteractionEnabled = false
        source.accessibilityElementsHidden = true
        return source
    }

    func updateUIView(_ source: Source, context: Context) {
        let scheme = context.environment.colorScheme
        let size = context.environment.dynamicTypeSize
        let direction = context.environment.layoutDirection
        let locale = context.environment.locale
        let zone = context.environment.timeZone
        let reduced = context.environment.accessibilityReduceMotion
        source.finish = finish
        source.drawPanel = { [weak source] anchor, session in
            // A date wheel owns its bottom-aligned surface and vertical pans.
            // Retain the editor's lifecycle and recheck the same source ticket
            // on confirmation, including when the editor is a full-screen cover.
            if kind == .wheel {
                return AnyView(panel
                    .environment(\.acceptMenuChoice, { action in source?.choose(action, for: session) })
                    .environment(\.colorScheme, scheme)
                    .environment(\.dynamicTypeSize, size)
                    .environment(\.layoutDirection, direction)
                    .environment(\.locale, locale)
                    .environment(\.timeZone, zone))
            }
            var surface = CommandSurface(kind: kind, anchor: anchor, panel: panel, reduced: reduced,
                                         finish: { action in source?.choose(action, for: session) })
            #if DEBUG && UNIPO_PERSONAL && targetEnvironment(simulator)
            surface.probe = { point in source?.probe(point, for: session) }
            #endif
            return AnyView(surface
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, size)
                .environment(\.layoutDirection, direction)
                .environment(\.locale, locale))
        }
        source.scheduleUpdate()
    }

    static func dismantleUIView(_ source: Source, coordinator: ()) { source.dispose() }

    /// A regular UIKit presentation owns the hit-test layer. Over-full-screen
    /// keeps the source view (including a writer in a fullScreenCover) mounted.
    final class Source: UIView {
        var drawPanel: ((CGRect, UUID) -> AnyView)?
        var finish: (((() -> Void)?) -> Void)?
        private weak var host: UIHostingController<AnyView>?
        private weak var presenter: UIViewController?
        private var session: UUID?
        private var selecting = false
        private var scheduled = false
        private var lastAnchor: CGRect?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { scheduleUpdate() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let presenter, convert(bounds, to: presenter.view) != lastAnchor {
                scheduleUpdate()
            }
        }

        func scheduleUpdate() {
            guard window != nil, !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.updatePanel()
            }
        }

        private var owner: UIViewController? {
            guard let window, var page = window.rootViewController else { return nil }
            var result: UIViewController?
            // An intermediate full-screen presenter may have its own view
            // detached. Find the page containing this source, never a sibling.
            while true {
                if let view = page.viewIfLoaded, view.window === window, isDescendant(of: view) {
                    result = page
                }
                guard let next = page.presentedViewController, next !== host else { break }
                page = next
            }
            guard let result, !result.isBeingDismissed else { return nil }
            return result
        }

        private func updatePanel() {
            guard !selecting, let drawPanel else { return }
            guard let page = owner else { detach(); return }
            let anchor = convert(bounds, to: page.view)
            if let host, let session, presenter === page, page.presentedViewController === host {
                guard !host.isBeingDismissed else { return }
                lastAnchor = anchor
                host.rootView = drawPanel(anchor, session)
                return
            }
            // Let a picker finish leaving, or the writer finish appearing.
            // Never dismiss another controller to get a turn.
            if let transition = page.presentedViewController?.transitionCoordinator ?? page.transitionCoordinator,
               transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
                   self?.scheduleUpdate()
               }) { return }
            guard host == nil, page.presentedViewController == nil,
                  window?.windowScene?.activationState == .foregroundActive else { return }
            let ticket = UUID()
            let controller = UIHostingController(rootView: drawPanel(anchor, ticket))
            controller.modalPresentationStyle = .overFullScreen
            controller.isModalInPresentation = true
            controller.view.backgroundColor = .clear
            controller.view.accessibilityViewIsModal = true
            lastAnchor = anchor
            session = ticket
            presenter = page
            host = controller
            page.present(controller, animated: false) { [weak self, weak controller, weak page] in
                guard self?.session != ticket, let controller, let page,
                      page.presentedViewController === controller, !controller.isBeingDismissed else { return }
                controller.dismiss(animated: false)
            }
        }

        func choose(_ action: (() -> Void)?, for ticket: UUID) {
            guard !selecting, session == ticket, let host, let page = owner,
                  presenter === page, page.presentedViewController === host,
                  !host.isBeingDismissed, host.presentedViewController == nil,
                  let window, window.windowScene?.activationState == .foregroundActive else { return }
            selecting = true
            // A choice can immediately open another writer, route or permission
            // prompt. Only run it once UIKit has released this exact presentation.
            host.dismiss(animated: false) { [weak self, weak page, weak window, host] in
                guard let self, self.session == ticket, self.selecting, self.host === host,
                      let page, self.owner === page, self.presenter === page,
                      page.presentedViewController == nil, let window, self.window === window,
                      window.windowScene?.activationState == .foregroundActive,
                      let finish = self.finish else { return }
                self.dispose()
                withExtendedLifetime(host) { finish(action) }
            }
        }

        #if DEBUG && UNIPO_PERSONAL && targetEnvironment(simulator)
        // Probe the first menu row once it has settled, without generating a
        // touch or logging any label, content, identity or view description.
        func probe(_ point: CGPoint, for ticket: UUID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.session == ticket, !self.selecting,
                      let window = self.window, let view = self.host?.viewIfLoaded,
                      view.window === window else { return }
                let hit = window.hitTest(view.convert(point, to: window), with: nil)
                let inside = hit === view || hit?.isDescendant(of: view) == true
                print("UniPO-CommandHit host=\(inside) inBounds=\(view.bounds.contains(point))")
            }
        }
        #endif

        func dispose() {
            finish = nil
            drawPanel = nil
            detach()
        }

        private func detach() {
            let current = host
            let page = presenter
            let wasSelecting = selecting
            host = nil
            presenter = nil
            session = nil
            selecting = false
            lastAnchor = nil
            if !wasSelecting, let current, let page, page.presentedViewController === current,
               !current.isBeingDismissed, !current.isBeingPresented {
                current.dismiss(animated: false)
            }
            if current != nil, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .layoutChanged, argument: nil)
            }
        }
    }
}

private struct CommandSurface: View {
    let kind: UniCommandKind
    let anchor: CGRect
    let panel: AnyView
    let reduced: Bool
    let finish: ((() -> Void)?) -> Void
    #if DEBUG && UNIPO_PERSONAL && targetEnvironment(simulator)
    var probe: ((CGPoint) -> Void)?
    #endif
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var menuWidth: CGFloat = 258
    @State private var contentHeight: CGFloat = 0
    @State private var entered = false
    @State private var closing = false
    @StateObject private var cancellation = DialogCancellation()

    var body: some View {
        GeometryReader { proxy in
            let area = proxy.frame(in: .global)
            let frame = panelFrame(in: area)
            let center = CGPoint(x: frame.midX - area.minX, y: frame.midY - area.minY)
            let corner: CGFloat = kind == .menu ? UniRadius.tile : UniRadius.card
            let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            ZStack(alignment: .topLeading) {
                UniColor.artInk.opacity(kind == .menu ? 0.12 : 0.34)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismissOutside)
                    .accessibilityHidden(true)
                ScrollView {
                    panel
                        .frame(maxWidth: .infinity)
                        .background {
                            GeometryReader { body in
                                Color.clear.onChange(of: body.size.height, initial: true) { _, value in
                                    guard value.isFinite, value > 0 else { return }
                                    contentHeight = ceil(value)
                                    if !closing { entered = true }
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: frame.width, height: frame.height)
                .background(UniColor.surface)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(UniColor.ink.opacity(contrast == .increased ? 0.4 : 0.08), lineWidth: 0.8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .shadow(color: UniColor.artInk.opacity(0.13), radius: 20, y: 7)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(kind.identifier)
                .accessibilityAction(.escape) { escape() }
                .scaleEffect(entered || reduced ? 1 : 0.94, anchor: pivot(frame))
                .position(center)
            }
            .tint(UniColor.link)
            .environmentObject(cancellation)
            .environment(\.acceptMenuChoice, select)
            .opacity(entered ? 1 : 0)
            .animation(reduced ? nil : (closing ? UniMotion.feedback : UniMotion.transition), value: entered)
            .onChange(of: entered) { _, visible in
                #if DEBUG && UNIPO_PERSONAL && targetEnvironment(simulator)
                if visible, kind == .menu {
                    probe?(CGPoint(x: frame.midX, y: frame.minY + min(29, frame.height / 2)))
                }
                #endif
                if visible, UIAccessibility.isVoiceOverRunning {
                    UIAccessibility.post(notification: .screenChanged, argument: nil)
                }
            }
        }
    }

    private func panelFrame(in area: CGRect) -> CGRect {
        let menu = kind == .menu
        let width = min(max(1, area.width - 28), menu ? min(316, menuWidth) : 344)
        let available = max(1, area.height - 26)
        let height = min(contentHeight > 0 ? contentHeight : 150, menu ? min(438, available) : available)
        if !menu {
            return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        }
        let trailing = anchor.midX > area.midX
        let targetX = trailing ? anchor.maxX - width : anchor.minX
        let below = area.maxY - anchor.maxY
        let above = anchor.minY - area.minY
        let targetY = below > height + 18 || below >= above ? anchor.maxY + 5 : anchor.minY - height - 5
        return CGRect(x: min(max(area.minX + 14, targetX), area.maxX - width - 14),
                      y: min(max(area.minY + 13, targetY), area.maxY - height - 13),
                      width: width, height: height)
    }

    private func pivot(_ frame: CGRect) -> UnitPoint {
        guard kind == .menu else { return .center }
        return UnitPoint(x: min(1, max(0, (anchor.midX - frame.minX) / frame.width)),
                         y: anchor.midY > frame.midY ? 1 : 0)
    }

    private func dismissOutside() {
        if kind == .menu || kind == .confirmation { choose(cancellation.action) }
    }

    private func escape() {
        if let cancel = cancellation.action { choose(cancel) }
        else { dismissOutside() }
    }

    private func select(_ action: @escaping () -> Void) {
        choose(action)
    }

    private func choose(_ action: (() -> Void)?) {
        guard entered, !closing else { return }
        closing = true
        if reduced { finish(action); return }
        withAnimation(UniMotion.feedback) { entered = false } completion: { finish(action) }
    }
}
