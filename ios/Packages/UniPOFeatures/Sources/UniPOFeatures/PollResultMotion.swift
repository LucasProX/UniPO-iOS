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
        let weight = Double(result.left.votes) / Double(result.total)
        return GeometryReader { proxy in
            BalanceBeam(leftShare: weight, inspectLeft: selectedLeft)
                .animation(still ? nil : UniMotion.settle, value: weight)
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
        .frame(height: 44)
        .accessibilityHidden(true)
    }

    private func side(_ side: PollBalance.Side, left: Bool) -> some View {
        let marked = selectedLeft == left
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
            .background(marked ? UniColor.ink.opacity(0.075) : Color.clear,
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
    let leftShare: Double
    let inspectLeft: Bool?

    var body: some View {
        GeometryReader { proxy in
            let reach = max(1, proxy.size.width * 0.25)
            let travel = CGFloat(leftShare - 0.5) * 14
            let halfLength = (reach * reach + travel * travel).squareRoot()
            let angle = atan2(-Double(travel), Double(reach))
            ZStack {
                Capsule().fill(UniColor.tertiary.opacity(0.52))
                    .frame(width: 3, height: 17).offset(y: 9)
                Capsule().fill(UniColor.tertiary.opacity(0.52))
                    .frame(width: 20, height: 2).offset(y: 17)
                Capsule().fill(UniColor.ink)
                    .frame(width: halfLength * 2, height: 2.5)
                    .rotationEffect(.radians(angle))
                Circle().fill(UniColor.surface).frame(width: 9, height: 9)
                    .overlay { Circle().strokeBorder(UniColor.ink, lineWidth: 2.5) }
                pan(left: true).offset(x: -reach, y: travel - 4)
                pan(left: false).offset(x: reach, y: -travel - 4)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func pan(left: Bool) -> some View {
        let inspecting = inspectLeft == left
        let hasVotes = left ? leftShare > 0 : leftShare < 1
        return VStack(spacing: 1) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(inspecting ? UniInsetAccent.peach.illustration : UniInsetAccent.graphite.illustration)
                .frame(width: 15, height: 9)
                .scaleEffect(inspecting ? 1.16 : 1, anchor: .bottom)
                .opacity(hasVotes ? 1 : 0)
            Capsule().fill(inspecting ? UniColor.warmLabel : UniColor.ink)
                .frame(width: 45, height: 5)
        }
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
