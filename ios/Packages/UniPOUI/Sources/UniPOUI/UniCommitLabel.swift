import SwiftUI

/// The parent owns the request. A new receipt is the only way to draw the
/// success mark. Layout stays at its intrinsic size throughout the transition.
public struct UniCommitLabel: View {
    let title: String
    let systemImage: String?
    let pending: Bool
    let receipt: Int
    let minWidth: CGFloat
    let height: CGFloat
    let stretch: Bool
    let passiveInk: Color?
    @State private var displayed: Int
    @State private var draw = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(_ title: String, systemImage: String? = nil, pending: Bool, receipt: Int,
                minWidth: CGFloat = 94, height: CGFloat = 44, stretch: Bool = false,
                passiveInk: Color? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.pending = pending
        self.receipt = receipt
        self.minWidth = minWidth
        self.height = height
        self.stretch = stretch
        self.passiveInk = passiveInk
        _displayed = State(initialValue: receipt)
    }

    private var success: Bool { !pending && receipt > 0 && receipt != displayed }
    private var compact: Bool { pending || success }
    private var label: some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage) }
            Text(title)
        }
        .uniFont(15, weight: .semibold)
        .multilineTextAlignment(.center)
        .foregroundStyle(passiveInk ?? UniColor.actionInk)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minWidth: minWidth, maxWidth: stretch ? .infinity : nil, minHeight: height)
    }

    public var body: some View {
        label.opacity(compact ? 0 : 1)
            .background {
                GeometryReader { proxy in
                    let side = min(proxy.size.height, height)
                    RoundedRectangle(cornerRadius: compact ? side / 2 : 16, style: .continuous)
                        .fill(compact || passiveInk == nil ? UniColor.actionFill : Color.clear)
                        .frame(width: compact ? side : proxy.size.width,
                               height: compact ? side : proxy.size.height)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .overlay {
                if pending {
                    UniBusy().tint(UniColor.actionInk).transition(.opacity)
                } else if success {
                    CommitTick().trim(from: 0, to: draw || reduced ? 1 : 0)
                        .stroke(UniColor.actionInk, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                        .frame(width: 19, height: 14)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .animation(reduced ? nil : UniMotion.transition, value: compact)
            .animation(reduced ? nil : UniMotion.feedback, value: pending)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(pending ? "提交中" : (success ? "已完成" : ""))
            .task(id: success) {
                guard success else { draw = false; return }
                let current = receipt
                do {
                    if !reduced { try await Task.sleep(for: .milliseconds(85)) }
                    withAnimation(reduced ? nil : .linear(duration: 0.2)) { draw = true }
                    try await Task.sleep(for: .milliseconds(580))
                } catch { return }
                guard receipt == current, !Task.isCancelled else { return }
                displayed = current
            }
    }
}

private struct CommitTick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.width * 0.35, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
