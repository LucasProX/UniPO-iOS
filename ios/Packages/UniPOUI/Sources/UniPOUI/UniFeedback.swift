import SwiftUI

/// Compact, stationary copy with a single moving stroke. A paused scene or
/// Reduce Motion still has the label and a visible partial ring.
public struct UniBusy: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @Environment(\.controlSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast
    private let title: String?

    public init(_ title: String? = nil) { self.title = title }

    private var diameter: CGFloat {
        switch size {
        case .mini: return 12
        case .small: return 15
        case .large, .extraLarge: return 23
        default: return 18
        }
    }

    public var body: some View {
        VStack(spacing: 9) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced || scene != .active)) { time in
                let period = 1.24
                let angle = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                let still = reduced || scene != .active
                let wave = 0.5 - 0.5 * cos(angle * 2 * Double.pi)
                ring(arc: still ? 0.34 : CGFloat(0.19 + 0.32 * wave))
                    .rotationEffect(.degrees(still ? -48 : angle * 360))
                    .transaction { $0.animation = nil }
            }
            .frame(width: diameter, height: diameter)
            if let title {
                Text(title).uniFont(13, weight: .medium).multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title ?? "加载中"))
    }

    private func ring(arc: CGFloat) -> some View {
        let width: CGFloat = size == .mini ? 1.6 : 2
        return ZStack {
            Circle().stroke(.tint, lineWidth: width).opacity(contrast == .increased ? 0.34 : 0.16)
            Circle().trim(from: 0, to: arc)
                .stroke(.tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        .padding(width / 2)
    }
}

/// Proportion with fixed end points. Polls, study plans and level progress
/// animate changes at their call site, never on an unrelated body refresh.
public struct UniMeter: View {
    private let progress: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    public init(value: Double, total: Double = 1) {
        if total > 0, total.isFinite, value.isFinite {
            progress = CGFloat(min(1, max(0, value / total)))
        } else {
            progress = 0
        }
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.tint).opacity(contrast == .increased ? 0.28 : 0.14)
                Capsule().fill(.tint).frame(width: max(0, proxy.size.width) * progress)
            }
        }
        .frame(height: contrast == .increased ? 6 : 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("进度")
        .accessibilityValue(Text("\(Int((progress * 100).rounded()))%"))
    }
}

private struct FeedbackLabel: LabelStyle {
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 14) {
            configuration.icon
                .uniFont(24, weight: .regular)
                .foregroundStyle(contrast == .increased ? UniColor.ink : UniColor.secondary)
                .frame(minWidth: 36, minHeight: 36)
                .accessibilityHidden(true)
            configuration.title
                .uniFont(16, weight: .semibold)
                .foregroundStyle(UniColor.ink)
        }
    }
}

/// The title and any recovery action stay independently reachable in VoiceOver.
/// No full-screen minimum height, so this also works in a short list section.
public struct UniFeedback<Heading: View, Detail: View, Actions: View>: View {
    private let heading: Heading
    private let detail: Detail
    private let actions: Actions

    public init(@ViewBuilder _ heading: () -> Heading, @ViewBuilder description: () -> Detail,
                @ViewBuilder actions: () -> Actions) {
        self.heading = heading()
        self.detail = description()
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 0) {
            heading.labelStyle(FeedbackLabel())
            detail.uniFont(14).foregroundStyle(UniColor.secondary)
                .lineSpacing(3).padding(.top, 7)
            actions.buttonStyle(UniAction()).padding(.top, 17)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 390)
        .padding(.vertical, 30)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

public extension UniFeedback where Heading == Label<Text, Image>, Detail == Text?, Actions == EmptyView {
    init(_ title: String, systemImage: String, description: Text? = nil) {
        self.heading = Label { Text(title) } icon: { Image(systemName: systemImage) }
        self.detail = description
        self.actions = EmptyView()
    }

    static func search(text: String) -> Self {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hint = query.isEmpty ? "换个关键词试试。" : "没有找到与「\(query)」相关的内容。"
        return Self("没有搜索结果", systemImage: "magnifyingglass", description: Text(hint))
    }
}

public extension View {
    /// Whole-page feedback may include server copy or a recovery action.
    /// Inline feedback uses its enclosing list's scroll view instead.
    func uniFeedbackPage() -> some View {
        ViewThatFits(in: .vertical) {
            self.fixedSize(horizontal: false, vertical: true)
            ScrollView { self }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
