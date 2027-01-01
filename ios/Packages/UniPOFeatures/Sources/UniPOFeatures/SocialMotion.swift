import SwiftUI
import UIKit
import UniPOUI

/// Both strokes keep their identity while the returned relationship changes.
private struct RelationshipStroke: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = progress
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 16, y: rect.minY + rect.height * y / 16)
        }
        var path = Path()
        path.move(to: point(2, 8))
        path.addLine(to: point(14 - 8 * t, 8 + 4 * t))
        path.move(to: point(8 - 2 * t, 14 - 2 * t))
        path.addLine(to: point(8 + 6 * t, 2 + 2 * t))
        return path
    }
}

struct SocialFollowLabel: View {
    let title: String
    let following: Bool
    let busy: Bool
    var wide = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size
    @State private var previous: Bool?

    var body: some View {
        let ink = following ? UniColor.ink : UniColor.actionInk
        // A profile can be refreshed before its posts arrive. Reveal the new
        // stroke as soon as the server returns the relationship for this user.
        let waiting = busy && (previous == nil || previous == following)
        HStack(spacing: wide ? 7 : 4) {
            if wide || !size.isAccessibilitySize || waiting {
                ZStack {
                    RelationshipStroke(progress: following ? 1 : 0)
                        .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .opacity(waiting ? 0 : 1)
                    if waiting { UniBusy().controlSize(.mini).tint(ink) }
                }
                .frame(width: wide ? 16 : 14, height: wide ? 16 : 14)
                .accessibilityHidden(true)
            }
            Text(title)
                .uniFont(wide ? 14 : 12, weight: .semibold)
                .lineLimit(size.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.85)
                .contentTransition(still ? .identity : .opacity)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, wide ? 12 : 10)
        .padding(.vertical, 5)
        .frame(minWidth: wide ? nil : 70, maxWidth: wide ? .infinity : nil, minHeight: wide ? 46 : 34)
        .background(following ? UniColor.mist : UniColor.actionFill, in: Capsule())
        .animation(still ? nil : UniMotion.settle, value: following)
        .frame(minHeight: 44).contentShape(Rectangle())
        .onChange(of: busy) { _, new in previous = new ? following : nil }
    }
}

private struct FoldedPlane: Shape {
    func path(in rect: CGRect) -> Path {
        let tip = CGPoint(x: rect.maxX - 1.5, y: rect.minY + 1.5)
        let fold = CGPoint(x: rect.midX - 1, y: rect.midY + 1)
        var path = Path()
        path.move(to: tip)
        path.addLine(to: CGPoint(x: rect.minX + 1, y: rect.midY - 2.5))
        path.addLine(to: fold)
        path.addLine(to: CGPoint(x: rect.midX + 2.5, y: rect.maxY - 1))
        path.closeSubpath()
        path.move(to: fold)
        path.addLine(to: tip)
        return path
    }
}

/// Press feedback is immediate. Only an accepted send from this composer
/// launches a plane. Retrying a price check and reading history never do.
struct SocialSendButton: View {
    let ready: Bool
    let sending: Bool
    let receipt: Int
    var promptMention: (() -> Void)? = nil
    let send: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let active = ready || sending
        let ink = active ? UniColor.actionInk : UniColor.tertiary
        Button {
            guard !sending, phase == .active else { return }
            if let promptMention { promptMention() }
            else if ready { send() }
        } label: {
            ZStack {
                Circle().fill(active ? UniColor.actionFill : (promptMention == nil ? UniColor.paper : Color.clear))
                plane(ink)
            }
            .frame(width: 36, height: 36)
            .clipShape(Circle())
            .animation(still ? nil : UniMotion.feedback, value: active)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.93, preserveBusyLabel: true))
        .disabled((!ready && promptMention == nil) || sending)
        .accessibilityLabel(promptMention == nil ? "发送" : "提醒群成员")
        .accessibilityValue(sending ? "正在发送" : "")
    }

    private var mention: some View {
        Image(systemName: "at")
            .font(.system(size: 21, weight: .regular)).foregroundStyle(UniColor.secondary)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func plane(_ ink: Color) -> some View {
        let icon = FoldedPlane()
            .stroke(ink, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
        if still || phase != .active {
            if sending { UniBusy().controlSize(.small).tint(ink) }
            else if promptMention != nil { mention }
            else { icon }
        } else {
            let waiting = sending
            let showMention = promptMention != nil
            icon.keyframeAnimator(initialValue: Double(1), trigger: receipt) { view, t in
                let outward = min(1, t / 0.60)
                let returning = max(0, (t - 0.60) / 0.40)
                let distance = t < 0.60 ? 26 * outward * outward : -5 * (1 - returning)
                let alpha = t < 0.60 ? min(1, 2 * (1 - outward)) : (showMention ? 0 : returning)
                view.offset(x: CGFloat(distance), y: CGFloat(-distance)).opacity(waiting ? 0 : alpha)
                    .overlay {
                        if waiting { UniBusy().controlSize(.small).tint(ink) }
                        else if showMention { mention.opacity(returning) }
                    }
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(0.0)
                    LinearKeyframe(1.0, duration: 0.44)
                }
            }
        }
    }
}

extension AnyTransition {
    /// Only arriving draft material moves. A revoked file or discarded reply
    /// must not remain visible as a fading snapshot.
    static var incomingDraft: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(y: 6))
            .combined(with: .scale(scale: 0.985, anchor: .bottom)), removal: .identity)
    }
}

/// The envelope folds shut for a newly arrived message. Merely opening this
/// control never acknowledges a read or alters the timeline's viewport.
private struct EnvelopeFold: Shape {
    var open: CGFloat
    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: 1, dy: 3.5)
        var path = Path(roundedRect: box, cornerRadius: 2.8)
        path.move(to: CGPoint(x: box.minX + 1, y: box.minY + 1.2))
        path.addLine(to: CGPoint(x: box.midX, y: box.midY + 1 - open * 9))
        path.addLine(to: CGPoint(x: box.maxX - 1, y: box.minY + 1.2))
        return path
    }
}

struct LatestMessageLabel: View {
    let count: Int
    let title: String
    let latest: Int64?
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    @State private var arrival = 0

    private func envelope(_ open: CGFloat) -> some View {
        EnvelopeFold(open: open)
            .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .frame(width: 18, height: 18)
            .offset(y: -2 * open).scaleEffect(1 + 0.10 * open)
            .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 6) {
            if count > 0 {
                if still || phase != .active { envelope(0) }
                else {
                    KeyframeAnimator(initialValue: Double.zero, trigger: arrival) { value in
                        envelope(CGFloat(value))
                    } keyframes: { _ in
                        KeyframeTrack {
                            CubicKeyframe(1.0, duration: 0.14)
                            CubicKeyframe(0.0, duration: 0.23)
                        }
                    }
                }
            } else { Image(systemName: "arrow.down").accessibilityHidden(true) }
            if !title.isEmpty {
                Text(title)
                    .monospacedDigit()
                    .contentTransition(still ? .identity : .numericText(value: Double(count)))
                    .transition(still ? .identity : .opacity.combined(with: .offset(y: 3)))
            }
        }
        .foregroundStyle(UniColor.link)
        .animation(still ? nil : UniMotion.change, value: count)
        // A viewport change alone must not look like an incoming message.
        .onChange(of: latest) { old, new in
            guard let new, new > (old ?? 0), count > 0, live,
                  !still, phase == .active else { return }
            arrival &+= 1
        }
    }
}

/// Feedback keeps a short-lived identifier only. Never read back a student's
/// clipboard or keep a second copy of their message for the animation.
struct SocialCopy: Equatable {
    let item: Int64
    let stamp = UUID()
    private let created = ContinuousClock().now

    @MainActor static func write(_ text: String, item: Int64) -> SocialCopy? {
        guard !text.isEmpty else { return nil }
        let board = UIPasteboard.general
        let before = board.changeCount
        board.string = text
        guard board.changeCount != before else { return nil }
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: "已复制")
        }
        return SocialCopy(item: item)
    }

    var recent: Bool { created.duration(to: ContinuousClock().now) < .milliseconds(1350) }
}

private struct CopyCompletion: ViewModifier {
    @Binding var receipt: SocialCopy?
    let item: Int64
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let current = receipt?.item == item && receipt?.recent == true
        content
            .opacity(current ? 0 : 1)
            .overlay {
                if current, let token = receipt {
                    ViewThatFits(in: .horizontal) {
                        Label("已复制", systemImage: "checkmark").fixedSize()
                        Image(systemName: "checkmark").dynamicTypeSize(...DynamicTypeSize.xxLarge).fixedSize()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(UniColor.link)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(still ? .identity : .opacity.combined(with: .offset(y: 4)))
                    .task(id: token.stamp) {
                        do { try await Task.sleep(for: .milliseconds(1350)) } catch { return }
                        if receipt == token { receipt = nil }
                    }
                }
            }
            .animation(still ? nil : UniMotion.change, value: current)
    }
}

extension View {
    func copyCompletion(_ receipt: Binding<SocialCopy?>, item: Int64) -> some View {
        modifier(CopyCompletion(receipt: receipt, item: item))
    }
}

/// Paint only in the bubble's existing spare width. The transcript uses the
/// actual message frames to decide when text has been visible long enough.
struct CopyMargin: View {
    let minimum: CGFloat
    let mine: Bool
    let item: Int64
    @Binding var receipt: SocialCopy?

    var body: some View {
        Spacer(minLength: minimum)
            .overlay(alignment: .top) {
                if receipt?.item == item {
                    GeometryReader { space in
                        if space.size.width >= 16 {
                            Color.clear
                                .frame(width: min(space.size.width, 72), height: 32)
                                .copyCompletion($receipt, item: item)
                                .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
                        }
                    }
                    .frame(height: 32)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
