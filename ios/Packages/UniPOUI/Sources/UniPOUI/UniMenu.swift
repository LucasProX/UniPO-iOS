import SwiftUI

/// Close the transient layer before handing a choice back to its source.
private struct MenuChoiceKey: EnvironmentKey {
    static let defaultValue: (@escaping () -> Void) -> Void = { action in action() }
}

private struct MenuViewerKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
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
    @Environment(\.isEnabled) private var enabled
    @State private var showing = false
    private let choices: Choices
    private let trigger: Trigger

    public init(@ViewBuilder _ choices: () -> Choices, @ViewBuilder label: () -> Trigger) {
        self.choices = choices()
        self.trigger = label()
    }

    public var body: some View {
        Button {
            guard enabled, phase == .active, !showing else { return }
            showing = true
        } label: {
            trigger.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.975))
        .accessibilityHint("展开选项")
        .uniCommandLayer($showing, kind: .menu) { MenuRows(choices: choices) }
    }
}

private struct MenuRows<Choices: View>: View {
    let choices: Choices

    var body: some View {
        VStack(alignment: .leading, spacing: 1) { choices }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .labelStyle(OptionLabelStyle())
            .textCase(nil)
            .coordinateSpace(name: "unipo.menu.rows")
    }
}

public extension View {
    /// A long press claims the touch only after recognition. Normal taps,
    /// scrolling, quick replies and row swipe actions remain available.
    func uniContextMenu<Choices: View>(enabled: Bool = true,
                                       @ViewBuilder _ choices: () -> Choices) -> some View {
        modifier(LongPressMenu(allowed: enabled, choices: choices()))
    }
}

private struct LongPressMenu<Choices: View>: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @State private var showing = false
    let allowed: Bool
    let choices: Choices

    func body(content: Content) -> some View {
        content
            .highPriorityGesture(
                LongPressGesture(minimumDuration: 0.44, maximumDistance: 10)
                    .onEnded { _ in open() },
                including: allowed && enabled ? .all : .subviews
            )
            .accessibilityAction(named: "更多操作", open)
            .sensoryFeedback(.impact(weight: .light), trigger: showing) { _, now in now }
            .uniCommandLayer($showing, kind: .menu) {
                MenuRows(choices: choices).buttonStyle(UniCommandAction(dialog: false))
            }
            .onChange(of: allowed) { _, now in if !now { showing = false } }
    }

    private func open() {
        guard allowed, enabled, phase == .active, !showing else { return }
        showing = true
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

struct OptionPress: ButtonStyle {
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        let compact = controlSize == .small
        return configuration.label
            .uniFont(compact ? 19 : 15, weight: .medium)
            .foregroundStyle(configuration.role == .destructive ? UniColor.danger : UniColor.ink)
            .multilineTextAlignment(.leading)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, compact ? 0 : 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: compact ? 44 : 46, alignment: compact ? .center : .leading)
            .background(configuration.isPressed ? UniColor.mist : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(enabled ? 1 : 0.47)
            .contentShape(Rectangle())
            .animation(reduced ? nil : UniMotion.feedback, value: configuration.isPressed)
            .modifier(OptionArrival())
    }
}

/// Use the laid-out row, not a model index. Optional actions, expanded
/// branches, and the row of reactions therefore enter in reading order.
private struct OptionArrival: ViewModifier {
    @State private var index: Int?

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear {
                        let y = proxy.frame(in: .named("unipo.menu.rows")).minY
                        index = y.isFinite ? Int(min(6, max(0, y / 46))) : 0
                    }
                }
            }
            .modifier(UniEntry(index: index ?? 0, visible: index != nil))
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
