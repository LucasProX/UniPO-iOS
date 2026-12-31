import SwiftUI

/// A 44-point hit area surrounds a 4-point track. Changes track the finger
/// directly; only the pressed state fades. Vertical swipes remain scrollable.
public struct UniRangeControl<Value: BinaryFloatingPoint>: View {
    @Binding private var value: Value
    private let limits: ClosedRange<Value>
    private let step: Value?
    private let onEditingChanged: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState private var dragging = false
    @State private var editing = false

    public init(value: Binding<Value>, in limits: ClosedRange<Value> = 0...1, step: Value? = nil,
                onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self._value = value
        self.limits = limits
        self.step = step
        self.onEditingChanged = onEditingChanged
    }

    private var span: Value { limits.upperBound - limits.lowerBound }
    private var fraction: CGFloat {
        guard value.isFinite, span.isFinite, span > 0 else { return 0 }
        return max(0, min(1, CGFloat((value - limits.lowerBound) / span)))
    }

    // Tracks may begin at 15% quality or 100% zoom. VoiceOver reads the
    // displayed amount, independent of the thumb's distance along the track.
    private var spokenValue: String {
        guard value.isFinite else { return "未设置" }
        let actual = min(limits.upperBound, max(limits.lowerBound, value))
        guard let percent = Int(exactly: (Double(actual) * 100).rounded()) else { return "未设置" }
        return "\(percent)%"
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - 24)
            let point = width * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(contrast == .increased ? UniColor.tertiary : UniColor.secondary.opacity(0.26))
                    .frame(width: width, height: 4)
                Capsule().fill(.tint).frame(width: point, height: 4)
                Circle().fill(.tint).frame(width: 20, height: 20)
                    .overlay { Circle().strokeBorder(UniColor.surface, lineWidth: 2) }
                    .shadow(color: UniColor.artInk.opacity(0.16), radius: 2, y: 1)
                    .scaleEffect(dragging && !reduced ? 1.13 : 1)
                    .animation(reduced ? nil : UniMotion.feedback, value: dragging)
                    .offset(x: direction == .rightToLeft ? 10 - point : point - 10)
            }
            .padding(.horizontal, 12)
            .frame(width: proxy.size.width, height: 44, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard enabled, width > 0 else { return }
                onEditingChanged(true)
                setPosition(tap.location.x, width: width)
                onEditingChanged(false)
            })
            .simultaneousGesture(drag(width))
        }
        .frame(minWidth: 70, maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        .onChange(of: dragging) { _, now in if !now { endEditing() } }
        .onDisappear { endEditing() }
        .opacity(enabled ? 1 : 0.42)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(spokenValue))
        .accessibilityAdjustableAction { adjustment in
            guard enabled else { return }
            let delta = step ?? (span / 50)
            onEditingChanged(true)
            defer { onEditingChanged(false) }
            switch adjustment {
            case .increment: setValue(value + delta)
            case .decrement: setValue(value - delta)
            @unknown default: break
            }
        }
    }

    private func drag(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .updating($dragging) { event, active, _ in
                if abs(event.translation.width) > abs(event.translation.height) { active = true }
            }
            .onChanged { event in
                guard enabled, width > 0, editing || abs(event.translation.width) > abs(event.translation.height) else { return }
                if !editing { editing = true; onEditingChanged(true) }
                setPosition(event.location.x, width: width)
            }
            .onEnded { _ in endEditing() }
    }

    private func endEditing() {
        if editing { editing = false; onEditingChanged(false) }
    }

    private func setPosition(_ x: CGFloat, width: CGFloat) {
        let position = min(1, max(0, (x - 12) / width))
        let logical = direction == .rightToLeft ? 1 - position : position
        setValue(limits.lowerBound + Value(logical) * span)
    }

    private func setValue(_ number: Value) {
        guard span.isFinite, span > 0, number.isFinite else { return }
        var result = number
        if let step, step > 0 {
            result = limits.lowerBound + ((number - limits.lowerBound) / step).rounded() * step
        }
        value = min(limits.upperBound, max(limits.lowerBound, result))
    }
}

public struct UniInputStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.uniFont(15).foregroundStyle(UniColor.ink).tint(UniColor.link)
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
