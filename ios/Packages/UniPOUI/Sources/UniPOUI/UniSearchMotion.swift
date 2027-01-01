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
    func path(in rect: CGRect) -> Path {
        let travel = max(0, rect.width - 44 - inset)
        let width = max(0, rect.width - max(0, rect.width - 44) * fraction)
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
    @Environment(\.layoutDirection) private var direction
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
        let sign: CGFloat = direction == .rightToLeft ? -1 : 1
        let travel = max(0, width - 44 - inset)
        content
            .opacity(1 - min(1, fraction * 2))
            .allowsHitTesting(!compact)
            .accessibilityHidden(compact)
            .background(UniColor.paper.opacity(min(1, fraction * 2)))
            .clipShape(SearchWindow(fraction: fraction, inset: inset))
            .overlay(alignment: .leading) {
                if !caption.isEmpty {
                    Text(caption).uniFont(15, weight: .semibold).foregroundStyle(UniColor.ink)
                        .lineLimit(1)
                        .frame(maxWidth: max(0, travel * fraction - 8), alignment: .leading)
                        .opacity(max(0, (fraction - 0.6) * 2.5))
                        .accessibilityHidden(!compact).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .leading) {
                // Keep the control and its touch target on the same trajectory,
                // including when a drag stops halfway through the collapse.
                if let activate {
                    Button(action: activate) {
                        lens.contentShape(Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("展开搜索")
                    .accessibilityIdentifier("search.compact.open")
                    .accessibilityHidden(!compact)
                    .offset(x: travel * fraction * sign)
                } else {
                    lens.offset(x: travel * fraction * sign)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
