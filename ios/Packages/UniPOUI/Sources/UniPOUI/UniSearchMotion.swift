import SwiftUI

/// The field keeps its real intrinsic height. Only the aperture and the lens
/// move, so narrowing the control never reflows the list or loses IME text.
private struct SearchWindow: Shape {
    var fraction: CGFloat
    var inset: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }
    func visibleWidth(in width: CGFloat) -> CGFloat {
        max(0, width - max(0, width - 44) * fraction)
    }
    func path(in rect: CGRect) -> Path {
        let travel = max(0, rect.width - 44 - inset)
        let width = visibleWidth(in: rect.width)
        let frame = CGRect(x: travel * fraction, y: 0, width: width, height: rect.height)
        let radius = min(rect.height / 2, UniRadius.control + 11 * fraction)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: frame)
    }
}

private struct SearchMotion: ViewModifier {
    let progress: CGFloat
    let inset: CGFloat
    let caption: String
    let activate: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var width: CGFloat = 0

    private var lens: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(UniColor.inkSoft)
            .frame(width: 44, height: 44)
    }

    func body(content: Content) -> some View {
        let compact = activate != nil && progress >= 0.5
        let fraction: CGFloat = reduce ? (compact ? 1 : 0) : progress
        let travel = max(0, width - 44 - inset)
        let window = SearchWindow(fraction: fraction, inset: inset)
        // Only the editor goes transparent. An overlay attached to a disabled
        // TextField can remain visible to VoiceOver but reject all touches.
        ZStack(alignment: .leading) {
            content
                .opacity(1 - min(1, fraction * 2))
                .allowsHitTesting(!compact)
                .accessibilityHidden(compact)
                .background(UniColor.paper.opacity(min(1, fraction * 2)))
                .clipShape(window)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }

            if !caption.isEmpty {
                Text(caption).uniFont(15, weight: .semibold).foregroundStyle(UniColor.ink)
                    .lineLimit(1)
                    .frame(maxWidth: max(0, travel * fraction - 8), alignment: .leading)
                    .opacity(max(0, (fraction - 0.6) * 2.5))
                    .accessibilityHidden(!compact).allowsHitTesting(false)
            }

            // If the scroll rests midway, the editor can already be hidden.
            // The whole remaining pill then opens it, down to the last 44 pt.
            HStack(spacing: 0) {
                Color.clear.frame(width: travel * fraction, height: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
                if let activate {
                    Button(action: activate) {
                        lens.frame(width: compact ? max(44, window.visibleWidth(in: width)) : 44,
                                   alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("展开搜索")
                    .accessibilityIdentifier(compact ? "search.compact.open" : "search.field.focus")
                    .accessibilityHidden(!compact)
                } else {
                    lens.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
    }
}

public extension View {
    func uniSearchReveal(open: Bool, originInset: CGFloat) -> some View {
        modifier(SearchMotion(progress: open ? 0 : 1, inset: originInset,
                              caption: "", activate: nil))
    }

    func uniScrollSearch(_ progress: CGFloat, active: Bool, caption: String,
                         activate: @escaping () -> Void) -> some View {
        modifier(SearchMotion(progress: active ? 0 : progress, inset: 0,
                              caption: caption, activate: activate))
    }

    /// Observe the list in its own scroll coordinates. Rubber-banding at
    /// the top and small sub-pixel changes must not animate the entire page.
    func uniTrackSearch(_ value: Binding<CGFloat>) -> some View {
        onGeometryChange(for: Int.self) { proxy in
            let offset = -proxy.frame(in: .scrollView).minY
            return Int(min(40, max(0, (offset - 8) / 2)))
        } action: { fraction in
            value.wrappedValue = CGFloat(fraction) / 40
        }
    }
}
