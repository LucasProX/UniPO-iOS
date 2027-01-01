import SwiftUI
import UniPOUI

/// Checklist changes draw by path length. The enclosing control owns the hit area and VoiceOver value.
struct CampusTaskMark: View {
    let done: Bool
    var square = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let border = RoundedRectangle(cornerRadius: square ? 6 : 11, style: .continuous)
        ZStack {
            border.fill(done ? UniColor.actionFill : Color.clear)
            border.strokeBorder(done ? UniColor.actionFill : UniColor.tertiary, lineWidth: 1.5)
            CompletedStroke()
                .trim(from: 0, to: done ? 1 : 0)
                .stroke(UniColor.actionInk, style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                .animation(still ? nil : (done ? UniMotion.transition.delay(0.045) : UniMotion.feedback), value: done)
        }
        .frame(width: 22, height: 22)
        .animation(still ? nil : UniMotion.feedback, value: done)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct CompletedStroke: Shape {
    func path(in rect: CGRect) -> Path {
        Path { line in
            line.move(to: CGPoint(x: rect.width * 0.24, y: rect.height * 0.50))
            line.addLine(to: CGPoint(x: rect.width * 0.43, y: rect.height * 0.69))
            line.addLine(to: CGPoint(x: rect.width * 0.77, y: rect.height * 0.32))
        }
    }
}

/// No placeholders, countdowns or animation on appearance. The ledger is the sole source of progress.
struct CampusProgressRing: View {
    let done: Int
    let total: Int
    let label: String
    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo: .caption) private var diameter: CGFloat = 54

    @ViewBuilder var body: some View {
        if total > 0, (0...total).contains(done) {
            let fraction = CGFloat(done) / CGFloat(total)
            let percent = done == total ? 100 : min(99, Int((fraction * 100).rounded()))
            let edge = min(diameter, 86)
            ZStack {
                Circle().strokeBorder(UniColor.ink.opacity(0.09), lineWidth: 4)
                Circle().inset(by: 2).trim(from: 0, to: fraction)
                    .stroke(UniColor.actionFill, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if done == total {
                    CampusTaskMark(done: true)
                        .transition(still ? .identity : .scale(scale: 0.8).combined(with: .opacity))
                } else {
                    Text("\(percent)%")
                        .font(.system(size: edge * 0.235, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(still ? .identity : .numericText())
                        .foregroundStyle(UniColor.ink)
                }
            }
            .frame(width: edge, height: edge)
            .animation(still ? nil : UniMotion.transition, value: fraction)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue("\(done) / \(total)，\(percent)%")
        }
    }
}

/// Inactive stays outlined until the check-in is acknowledged. Size tracks the user's own best run.
struct CampusStreakFlame: View {
    let streak: Int
    let best: Int
    let logged: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let fraction = CGFloat(max(0, streak)) / CGFloat(max(1, best, streak))
        ZStack {
            Circle().fill((logged ? UniInsetAccent.peach.bright : UniColor.ink).opacity(0.10))
            if logged {
                Image(systemName: "flame.fill")
                    .foregroundStyle(UniInsetAccent.peach.illustration)
                    .scaleEffect(0.82 + fraction * 0.18, anchor: .bottom)
                    .transition(still ? .identity : .scale(scale: 0.70, anchor: .bottom).combined(with: .opacity))
            } else {
                Image(systemName: "flame")
                    .foregroundStyle(UniColor.secondary)
                    .transition(still ? .identity : .opacity)
            }
        }
        .font(.system(size: 22, weight: .medium))
        .frame(width: 38, height: 38)
        .animation(still ? nil : UniMotion.settle, value: logged)
        .animation(still ? nil : UniMotion.change, value: fraction)
        .accessibilityHidden(true)
    }
}
