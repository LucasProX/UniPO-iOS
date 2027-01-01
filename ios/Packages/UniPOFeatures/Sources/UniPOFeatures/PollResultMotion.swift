import SwiftUI
import UniPOUI

/// Only pass an already disclosed, complete, single-choice result. A missing
/// option or a partial page cannot be represented by the opposite side.
struct PollBalance {
    struct Side {
        let name: String
        let votes: Int
    }

    let left: Side
    let right: Side
    let total: Int

    init?(_ first: Side, _ second: Side, total: Int) {
        guard total > 0, first.votes >= 0, second.votes >= 0,
              first.votes <= total, second.votes == total - first.votes,
              !first.name.isEmpty, !second.name.isEmpty else { return nil }
        self.left = first
        self.right = second
        self.total = total
    }

    func comparison(left selectedLeft: Bool) -> String {
        let selected = selectedLeft ? left : right
        let other = selectedLeft ? right : left
        let difference = selected.votes - other.votes
        if difference == 0 { return "「\(selected.name)」与「\(other.name)」票数相同" }
        let direction = difference > 0 ? "多" : "少"
        return "「\(selected.name)」比「\(other.name)」\(direction) \(abs(difference)) 票"
    }
}

/// Touch either label or scrub across the beam to compare the two sides.
/// Comparison never votes. Only fresh results can change the tilt.
struct PollBalancePanel: View {
    let result: PollBalance
    @State private var comparedLeft: Bool?
    @GestureState private var tracingLeft: Bool? = nil
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size

    private var selectedLeft: Bool? { tracingLeft ?? comparedLeft }

    var body: some View {
        let rows = size >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(spacing: 6) {
            if !size.isAccessibilitySize { beam }
            rows {
                side(result.left, left: true)
                side(result.right, left: false)
            }
            if let selectedLeft {
                Text(result.comparison(left: selectedLeft))
                    .font(.footnote.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(still ? .identity : .opacity)
                    .accessibilityIdentifier("poll.balance.difference")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .uniInsetCard(.graphite, radius: 20)
        .animation(still ? nil : UniMotion.change, value: selectedLeft)
    }

    private var beam: some View {
        GeometryReader { proxy in
            BalanceBeam(result: result, inspectLeft: selectedLeft)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .updating($tracingLeft) { drag, selection, _ in
                            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                            selection = drag.location.x < proxy.size.width / 2
                        }
                        .onEnded { drag in
                            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                            comparedLeft = drag.location.x < proxy.size.width / 2
                        }
                )
        }
        .frame(height: 74)
        .accessibilityHidden(true)
    }

    private func side(_ side: PollBalance.Side, left: Bool) -> some View {
        let marked = selectedLeft == left
        let accent = left ? UniInsetAccent.peach : .aqua
        let share = Double(side.votes) / Double(result.total)
        let layout = size >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(VStackLayout(alignment: .center, spacing: 3))
        return Button {
            comparedLeft = comparedLeft == left ? nil : left
        } label: {
            layout {
                Text(share, format: .percent.precision(.fractionLength(1)))
                    .font(.title3.bold()).monospacedDigit()
                    .contentTransition(still ? .identity : .numericText(value: share))
                    .animation(still ? nil : UniMotion.change, value: share)
                    .foregroundStyle(UniColor.ink)
                Text(verbatim: side.name).font(.footnote.weight(.medium))
                    .foregroundStyle(UniColor.secondary)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(size >= .xxLarge ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: size >= .xxLarge ? .leading : .center)
            .background(marked ? accent.bright.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.98))
        .accessibilityLabel(side.name)
        .accessibilityValue("\(side.votes) 票，" + share.formatted(.percent.precision(.fractionLength(1))))
        .accessibilityAddTraits(marked ? .isSelected : [])
        .accessibilityHint(marked ? "收起票数对比" : "比较票数，不会投票")
        .accessibilityIdentifier(left ? "poll.balance.left" : "poll.balance.right")
    }
}

private struct BalanceBeam: View {
    let result: PollBalance
    let inspectLeft: Bool?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var settled = false

    // Both hanging points are calculated from one tilt. The pans stay level.
    private var travel: CGFloat {
        let share = Double(result.left.votes) / Double(result.total)
        return still || settled ? CGFloat(share - 0.5) * 24 : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let reach = max(1, proxy.size.width * 0.25 + 3)
            let halfLength = (reach * reach + travel * travel).squareRoot()
            let angle = atan2(-Double(travel), Double(reach))
            let halfTray = min(30, reach * 0.58)
            ZStack {
                Capsule().fill(UniColor.tertiary.opacity(0.46))
                    .frame(width: 3.5, height: 48).offset(y: 24)
                Capsule().fill(UniColor.tertiary.opacity(0.55))
                    .frame(width: 28, height: 4).offset(y: 48)
                Capsule().fill(UniColor.inkSoft)
                    .frame(width: halfLength * 2, height: 3)
                    .rotationEffect(.radians(angle))
                Circle().fill(UniColor.surface).frame(width: 11, height: 11)
                    .overlay { Circle().strokeBorder(UniColor.inkSoft, lineWidth: 3) }
                BalanceTray(halfWidth: halfTray, votes: result.left.votes, accent: .peach,
                            inspecting: inspectLeft == true)
                    .offset(x: -reach, y: travel)
                BalanceTray(halfWidth: halfTray, votes: result.right.votes, accent: .aqua,
                            inspecting: inspectLeft == false)
                    .offset(x: reach, y: -travel)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .offset(y: 19 - proxy.size.height / 2)
            .animation(still ? nil : UniMotion.settle, value: travel)
        }
        .onAppear { settled = true }
    }
}

/// The slips are decorative. Exact totals are available on the two buttons.
/// A five-slip cap keeps the view count constant even for school-wide voting.
private struct BalanceTray: View {
    let halfWidth: CGFloat
    let votes: Int
    let accent: UniInsetAccent
    let inspecting: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast

    private let drop: CGFloat = 36
    private var layers: Int { min(5, max(0, votes)) }
    private func slip(_ index: Int) -> some View {
        let width = halfWidth * (1.06 - CGFloat(index) * 0.145)
        return Capsule()
            .fill(accent.illustration)
            .frame(width: width, height: 3.8)
            .offset(y: drop - 7.5 - 4.85 * CGFloat(index))
            .transition(still ? .identity : .opacity.combined(with: .offset(x: 0, y: -7)))
    }

    var body: some View {
        ZStack {
            Path { cord in
                cord.move(to: CGPoint(x: 0, y: drop))
                cord.addLine(to: CGPoint(x: halfWidth, y: 0))
                cord.addLine(to: CGPoint(x: halfWidth * 2, y: drop))
            }
            .stroke(UniColor.tertiary.opacity(contrast == .increased ? 1 : 0.44),
                    style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            .frame(width: halfWidth * 2, height: drop)
            .offset(y: drop / 2)
            Circle().fill(UniColor.inkSoft).frame(width: 6, height: 6)
            Capsule().fill(accent.bright)
                .frame(width: 2 * halfWidth + 3, height: inspecting ? 5 : 4)
                .offset(y: drop)
            ForEach(0..<layers, id: \.self) { index in slip(index) }
        }
        .animation(still ? nil : UniMotion.transition, value: layers)
    }
}

/// Invalid or stale denominators are not drawn as a full bar. The numeric
/// count remains a separate accessible label supplied by the owning row.
struct PollShareTrack: View {
    let votes: Int
    let total: Int
    var emphasized = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if total > 0, votes >= 0, votes <= total {
            let share = CGFloat(votes) / CGFloat(total)
            GeometryReader { bounds in
                ZStack(alignment: .leading) {
                    Capsule().fill(UniColor.ink.opacity(contrast == .increased ? 0.16 : 0.075))
                    Capsule().fill(emphasized ? UniColor.ink : UniColor.tertiary)
                        .frame(width: bounds.size.width * share)
                        .animation(still ? nil : UniMotion.transition, value: share)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }
}
