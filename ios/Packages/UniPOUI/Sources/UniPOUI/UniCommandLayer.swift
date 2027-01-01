import SwiftUI
import UIKit

enum UniCommandKind {
    case menu, confirmation, alert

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
                   phase == .active, enabled || kind != .menu {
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
            .onChange(of: enabled) { _, now in if !now, kind == .menu { cancel() } }
            .onChange(of: phase) { _, now in if now != .active, kind == .menu { cancel() } }
            .onDisappear {
                visible = false
                if kind == .menu { cancel() }
            }
    }

    private func finish(_ action: (() -> Void)?) {
        guard visible, presented, phase == .active, openedFor == viewer else { return }
        // A dialog's Binding setter may release the target used by its action.
        // A menu, in contrast, must close before the next route is opened.
        if kind == .menu {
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
        let reduced = context.environment.accessibilityReduceMotion
        source.finish = finish
        source.drawPanel = { [weak source] anchor in
            AnyView(CommandSurface(kind: kind, anchor: anchor, panel: panel, reduced: reduced) { action in
                source?.choose(action)
            }
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
            .environment(\.layoutDirection, direction)
            .environment(\.locale, locale))
        }
        source.scheduleUpdate()
    }

    static func dismantleUIView(_ source: Source, coordinator: ()) { source.dispose() }

    /// Parent a transparent host only while open. Neither SwiftUI's owner nor
    /// its keyboard, drafts and session observers receive a presentation exit.
    final class Source: UIView {
        var drawPanel: ((CGRect) -> AnyView)?
        var finish: (((() -> Void)?) -> Void)?
        private weak var host: UIHostingController<AnyView>?
        private var scheduled = false
        private var lastAnchor: CGRect?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { scheduleUpdate() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let parent = host?.parent, convert(bounds, to: parent.view) != lastAnchor {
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
            guard var page = window?.rootViewController else { return nil }
            while let next = page.presentedViewController, let view = next.viewIfLoaded,
                  isDescendant(of: view) {
                page = next
            }
            guard let view = page.viewIfLoaded, isDescendant(of: view),
                  !page.isBeingDismissed else { return nil }
            return page
        }

        private func updatePanel() {
            guard let page = owner, let drawPanel else { detach(); return }
            let anchor = convert(bounds, to: page.view)
            if let host, host.parent === page {
                lastAnchor = anchor
                host.rootView = drawPanel(anchor)
                return
            }
            detach()
            let controller = UIHostingController(rootView: drawPanel(anchor))
            page.addChild(controller)
            controller.view.backgroundColor = .clear
            controller.view.accessibilityViewIsModal = true
            controller.view.frame = page.view.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            page.view.addSubview(controller.view)
            controller.didMove(toParent: page)
            lastAnchor = anchor
            host = controller
        }

        func choose(_ action: (() -> Void)?) {
            guard let host, let finish, let page = owner, host.parent === page,
                  window?.windowScene?.activationState == .foregroundActive else { return }
            // Retain SwiftUI's live button configuration until trigger() returns.
            withExtendedLifetime(host) {
                dispose()
                finish(action)
            }
        }

        func dispose() {
            finish = nil
            drawPanel = nil
            detach()
        }

        private func detach() {
            guard let host else { return }
            self.host = nil
            lastAnchor = nil
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            if UIAccessibility.isVoiceOverRunning {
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
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: frame.width, height: frame.height)
                .background(UniColor.surface)
                .clipShape(shape)
                .overlay(shape.strokeBorder(UniColor.ink.opacity(contrast == .increased ? 0.4 : 0.08), lineWidth: 0.8))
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
