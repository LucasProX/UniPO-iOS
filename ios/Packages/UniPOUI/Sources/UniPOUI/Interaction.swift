import SwiftUI

public struct TactileButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    private let scale: CGFloat
    private let preserveBusyLabel: Bool
    public init(scale: CGFloat = 0.974, preserveBusyLabel: Bool = false) {
        self.scale = scale
        self.preserveBusyLabel = preserveBusyLabel
    }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(!enabled && !preserveBusyLabel ? 0.42 : configuration.isPressed ? (reduceMotion ? 0.68 : 0.86) : 1)
            .animation(reduceMotion ? nil : configuration.isPressed ?
                       UniMotion.feedback : UniMotion.change,
                       value: configuration.isPressed)
    }
}

private struct UniTopAction: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? UniColor.danger : UniColor.inkSoft)
            .frame(minWidth: 40, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.38 : configuration.isPressed ? 0.68 : 1)
            .scaleEffect(!reduced && configuration.isPressed ? 0.969 : 1)
            .animation(reduced ? nil : UniMotion.feedback, value: configuration.isPressed)
    }
}

/// Individual controls in the navigation bar have the same ink and hit targets
/// as their counterparts in a page. The system still manages pop and keyboard.
public struct UniTopItem<Content: View>: ToolbarContent {
    private let placement: ToolbarItemPlacement
    private let content: Content

    public init(placement: ToolbarItemPlacement, @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.content = content()
    }

    @ToolbarContentBuilder public var body: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) {
                content.tint(UniColor.inkSoft).buttonStyle(UniTopAction())
            }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) {
                content.tint(UniColor.inkSoft).buttonStyle(UniTopAction())
            }
        }
        #else
        ToolbarItem(placement:placement) { content.tint(UniColor.inkSoft).buttonStyle(UniTopAction()) }
        #endif
    }
}

public struct UniTopGroup<Content: View>: ToolbarContent {
    private let placement: ToolbarItemPlacement
    private let content: Content

    public init(placement: ToolbarItemPlacement, @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.content = content()
    }

    @ToolbarContentBuilder public var body: some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ToolbarItemGroup(placement: placement) {
                content.tint(UniColor.inkSoft).buttonStyle(UniTopAction())
            }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItemGroup(placement: placement) {
                content.tint(UniColor.inkSoft).buttonStyle(UniTopAction())
            }
        }
        #else
        ToolbarItemGroup(placement:placement) { content.tint(UniColor.inkSoft).buttonStyle(UniTopAction()) }
        #endif
    }
}

/// Compact actions use the label width, unlike a full-page submit button.
public struct UniAction: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    private let primary: Bool

    public init(primary: Bool = false) { self.primary = primary }

    public func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        let destructive = configuration.role == .destructive
        let ink = destructive ? UniColor.danger : UniColor.link
        let fill = destructive ? UniColor.dangerFill : UniColor.actionFill
        return configuration.label
            .uniFont(small ? 13 : 15, weight: .semibold)
            .foregroundStyle(primary ? Color.white : ink)
            .padding(.horizontal, small ? 11 : 15)
            .padding(.vertical, small ? 6 : 10)
            .frame(minHeight: small ? 32 : 42)
            .background(primary ? fill : ink.opacity(0.085),
                        in: RoundedRectangle(cornerRadius: small ? 9 : 12, style: .continuous))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.76 : 1)
            .scaleEffect(!reduced && configuration.isPressed ? 0.98 : 1)
            .animation(reduced ? nil : UniMotion.feedback, value: configuration.isPressed)
    }
}

/// A single moving rule marks the current filter. Large type and long, localized
/// labels scroll in one row so filters never push the results off a small screen.
public struct UniChoiceBar<Value: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var enabled
    @Namespace private var line
    @Binding private var selection: Value
    private let title: String
    private let values: [Value]
    private let label: (Value) -> String

    public init(_ title: String, selection: Binding<Value>, _ choices: [(Value, String)]) {
        self.init(title, selection: selection, values: choices.map(\.0)) { value in
            choices.first { $0.0 == value }?.1 ?? ""
        }
    }

    public init(_ title: String, selection: Binding<Value>, values: [Value],
                label: @escaping (Value) -> String) {
        self.title = title
        self._selection = selection
        self.values = values
        self.label = label
    }

    public var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                scrolling
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) {
                        ForEach(values, id: \.self) { item in option(item, expand: true) }
                    }
                    scrolling
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .opacity(enabled ? 1 : 0.5)
        .animation(reduced ? nil : UniMotion.change, value: selection)
    }

    private var scrolling: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(values, id: \.self) { item in option(item, expand: false).id(item) }
                }
            }
            .onChange(of: selection, initial: true) { old, new in
                withAnimation(reduced || old == new ? nil : UniMotion.change) {
                    proxy.scrollTo(new, anchor: .center)
                }
            }
        }
    }

    private func option(_ item: Value, expand: Bool) -> some View {
        let active = selection == item
        return Button {
            if !active { selection = item }
        } label: {
            ZStack {
                Text(label(item)).uniFont(15, weight: .semibold).hidden().accessibilityHidden(true)
                Text(label(item)).uniFont(15, weight: active ? .semibold : .regular)
            }
            .fixedSize()
            .foregroundStyle(active ? UniColor.ink : UniColor.secondary)
            .padding(.horizontal, 7)
            .frame(minWidth: 44, maxWidth: expand ? .infinity : nil, minHeight: 44)
            .overlay(alignment: .bottom) {
                if active {
                    Capsule().fill(UniColor.link).frame(width: 20, height: 2.5)
                        .matchedGeometryEffect(id: "active", in: line).padding(.bottom, 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.985))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Editors share a single continuous paper surface with inset hairlines. List
/// preserves row swipes, accessibility grouping and native keyboard avoidance.
public struct UniEditor<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        List {
            content
                .listRowBackground(UniColor.surface)
                .listRowInsets(EdgeInsets(top: 11, leading: 20, bottom: 11, trailing: 20))
                .listRowSeparatorTint(UniColor.mist)
                .listSectionSeparator(.hidden)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 50)
        .headerProminence(.increased)
        .scrollContentBackground(.hidden)
        .background(UniColor.surface)
        .tint(UniColor.link)
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Directory, reading and management pages keep native row reuse, swipe
/// actions and VoiceOver ordering. Insets and ink follow the content density.
public enum UniListPurpose { case directory, reading, management }

public struct UniDirectory<Content: View>: View {
    private let purpose: UniListPurpose
    private let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ purpose: UniListPurpose = .directory, @ViewBuilder content: () -> Content) {
        self.purpose = purpose
        self.content = content()
    }

    private var rowInsets: EdgeInsets {
        let side: CGFloat = typeSize.isAccessibilitySize ? 16 : 19
        let gap: CGFloat = purpose == .reading ? 15 : (purpose == .management ? 11 : 9)
        return EdgeInsets(top: gap, leading: side, bottom: gap, trailing: side)
    }

    public var body: some View {
        List {
            content
                .listRowBackground(UniColor.surface)
                .listRowInsets(rowInsets)
                .listRowSeparatorTint(contrast == .increased ? UniColor.tertiary : UniColor.mist)
                .listSectionSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(UniColor.surface)
        .environment(\.defaultMinListRowHeight, purpose == .management ? 52 : 48)
        .headerProminence(.increased)
        .textCase(nil)
        .tint(UniColor.link)
        .scrollDismissesKeyboard(.interactively)
    }
}
