import SwiftUI

/// One set of strokes remains in place while a control changes function.
public struct UniMorphMark: View {
    public enum Source { case menu, plus }
    let open: Bool
    let source: Source
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(open: Bool, source: Source = .menu) {
        self.open = open
        self.source = source
    }

    public var body: some View {
        GeometryReader { box in
            let side = min(box.size.width, box.size.height)
            ZStack {
                Capsule().frame(width: side, height: max(1.7, side * 0.096))
                    .rotationEffect(.degrees(open ? 45 : 0))
                    .offset(y: open || source == .plus ? 0 : -side * 0.31)
                if source == .menu {
                    Capsule().frame(width: side, height: max(1.7, side * 0.096))
                        .scaleEffect(x: open ? 0.01 : 1, y: 1).opacity(open ? 0 : 1)
                }
                Capsule().frame(width: side, height: max(1.7, side * 0.096))
                    .rotationEffect(.degrees(open ? (source == .plus ? 135 : -45) : (source == .plus ? 90 : 0)))
                    .offset(y: open || source == .plus ? 0 : side * 0.31)
            }
            .frame(width: box.size.width, height: box.size.height)
        }
        .animation(reduced ? nil : UniMotion.settle, value: open)
        .accessibilityHidden(true)
    }
}

private enum UniSelectedTabKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let selected = nextValue() { value = selected }
    }
}

public extension View {
    func uniTabMark(_ selected: Bool) -> some View {
        anchorPreference(key: UniSelectedTabKey.self, value: .bounds) { selected ? $0 : nil }
    }

    /// Attach to the content row inside the scroller. Offsets and dragging do
    /// not change the marker's local coordinates or restart the animation.
    func uniTabRail(width: CGFloat = 22, bottom: CGFloat = 2, tint: Color = UniColor.link) -> some View {
        overlayPreferenceValue(UniSelectedTabKey.self) { selected in
            GeometryReader { box in
                if let selected {
                    let bounds = box[selected]
                    UniTabLine(center: bounds.midX, width: width, tint: tint)
                        .position(x: 0, y: bounds.maxY - bottom - 1.5)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .transformPreference(UniSelectedTabKey.self) { $0 = nil }
    }
}

private struct UniTabLine: View {
    let center: CGFloat
    let width: CGFloat
    let tint: Color
    @State private var left: CGFloat?
    @State private var right: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let start = left ?? center
        let end = right ?? center
        Capsule().fill(tint)
            .frame(width: max(width, end - start + width), height: 2.8)
            .offset(x: (start + end) * 0.5)
            .task(id: center) {
                guard !Task.isCancelled else { return }
                guard let first = left, let last = right, !reduced,
                      abs(center - (first + last) / 2) > 1 else {
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) { left = center; right = center }
                    return
                }
                let moveRight = center >= (first + last) / 2
                // Interruptions retarget the moving end immediately. A stale
                // task never gets to pull the trailing edge back afterwards.
                withAnimation(UniMotion.transition) {
                    if moveRight { right = center } else { left = center }
                }
                do { try await Task.sleep(for: .milliseconds(58)) } catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(UniMotion.settle) {
                    if moveRight { left = center } else { right = center }
                }
            }
    }
}

/// Enter with a slight vertical offset. Removal cancels the stagger immediately.
public struct UniEntry: ViewModifier {
    public let index: Int
    public let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    public init(index: Int, visible: Bool) { self.index = index; self.visible = visible }
    public func body(content: Content) -> some View {
        content.opacity(visible ? 1 : 0)
            .offset(y: visible || reduced ? 0 : 10)
            .animation(reduced ? nil : (visible ? UniMotion.entry(index) : UniMotion.feedback), value: visible)
    }
}
