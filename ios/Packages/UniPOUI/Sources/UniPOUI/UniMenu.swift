import SwiftUI

/// Only the anchored presentation is provided by the system. Menu rows use
/// the same typography, motion and selection colors as the rest of the page.
private struct MenuChoiceKey: EnvironmentKey {
    static let defaultValue: (@escaping () -> Void) -> Void = { action in action() }
}

private struct MenuViewerKey: EnvironmentKey {
    static let defaultValue = ""
}

private extension EnvironmentValues {
    var acceptMenuChoice: (@escaping () -> Void) -> Void {
        get { self[MenuChoiceKey.self] }
        set { self[MenuChoiceKey.self] = newValue }
    }
}

public extension EnvironmentValues {
    /// A menu must not finish an operation under a replacement account.
    var uniMenuViewer: String {
        get { self[MenuViewerKey.self] }
        set { self[MenuViewerKey.self] = newValue }
    }
}

public struct UniMenu<Choices: View, Trigger: View>: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.isEnabled) private var enabled
    @Environment(\.uniMenuViewer) private var viewer
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 256
    @State private var showing = false
    @State private var openedFor: String?
    @State private var contentHeight: CGFloat = 152
    @State private var pending: (() -> Void)?
    private let choices: Choices
    private let trigger: Trigger

    public init(@ViewBuilder _ choices: () -> Choices, @ViewBuilder label: () -> Trigger) {
        self.choices = choices()
        self.trigger = label()
    }

    public var body: some View {
        Button {
            guard enabled, phase == .active, !showing, pending == nil else { return }
            openedFor = viewer
            showing = true
        } label: {
            trigger.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.975))
        .accessibilityHint("展开选项")
        .popover(isPresented: $showing, attachmentAnchor: .rect(.bounds)) {
            menuContent
                .presentationCompactAdaptation(.popover)
                .presentationBackground(UniColor.surface)
                .onDisappear(perform: finish)
        }
        .onChange(of: phase) { _, now in if now != .active { cancel() } }
        .onChange(of: viewer) { _, _ in cancel() }
        .onChange(of: enabled) { _, now in if !now { cancel() } }
        .onDisappear(perform: cancel)
    }

    private var menuContent: some View {
        let limit: CGFloat = heightClass == .compact ? 224 : 414
        let desired = min(limit, max(56, contentHeight))
        // A single scroll tree keeps an expanded second level open as the
        // menu grows. Moving the content between two candidate trees would
        // reset the branch state as soon as it no longer fits on screen.
        return ScrollView {
            rows.background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                        guard height.isFinite, height > 0 else { return }
                        contentHeight = ceil(height)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: min(310, width), maxWidth: min(310, width))
        .frame(minHeight: 0, idealHeight: desired, maxHeight: desired)
        .background(UniColor.surface)
        .tint(UniColor.link)
        .environment(\.acceptMenuChoice, select)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 1) { choices }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .labelStyle(OptionLabelStyle())
            .textCase(nil)
    }

    private func select(_ action: @escaping () -> Void) {
        guard showing, pending == nil, openedFor == viewer, phase == .active, enabled else { return }
        pending = action
        showing = false
    }

    // Close the transient control before presenting a writer, permission
    // prompt, navigation destination or file picker from the original page.
    private func finish() {
        let valid = enabled && phase == .active && openedFor == viewer
        let action = pending
        pending = nil
        openedFor = nil
        if valid { action?() }
    }

    private func cancel() {
        pending = nil
        openedFor = nil
        showing = false
    }
}

public extension UniMenu where Trigger == SwiftUI.Label<Text, Image> {
    init(_ title: String, @ViewBuilder content: () -> Choices) {
        self.init(content) { Label(title, systemImage: "chevron.down") }
    }
}

private struct OptionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            configuration.icon.uniFont(16, weight: .medium)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            configuration.title
        }
    }
}

private struct OptionPress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uniFont(15, weight: .medium)
            .foregroundStyle(configuration.role == .destructive ? UniColor.danger : UniColor.ink)
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(configuration.isPressed ? UniColor.mist : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(enabled ? 1 : 0.47)
            .contentShape(Rectangle())
            .animation(reduced ? nil : UniMotion.feedback, value: configuration.isPressed)
    }
}

public struct UniMenuOption<Content: View>: View {
    @Environment(\.acceptMenuChoice) private var select
    private let role: ButtonRole?
    private let action: () -> Void
    private let content: Content

    public init(role: ButtonRole? = nil, action: @escaping () -> Void,
                @ViewBuilder label: () -> Content) {
        self.role = role
        self.action = action
        self.content = label()
    }

    public var body: some View {
        Button(role: role) { select(action) } label: { content }
            .buttonStyle(OptionPress())
    }
}

public extension UniMenuOption where Content == SwiftUI.Label<Text, Image> {
    init(_ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Label(title, systemImage: systemImage) }
    }
}

public extension UniMenuOption where Content == Text {
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

/// The second level expands in place; it never presents another menu.
public struct UniMenuBranch<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = false
    private let title: String
    private let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduced ? nil : UniMotion.change) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(title)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .uniFont(12, weight: .semibold)
                        .foregroundStyle(UniColor.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(OptionPress())
            .accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.leading, 14)
                    .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 10))
                    .transition(.opacity)
            }
        }
    }
}
