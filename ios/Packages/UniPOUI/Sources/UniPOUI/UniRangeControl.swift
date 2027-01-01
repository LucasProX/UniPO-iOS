import SwiftUI

/// The OS draws the slider. Keep application bounds, live callbacks and exact VoiceOver units.
public struct UniRangeControl<Value: BinaryFloatingPoint>: View {
    @Binding private var value: Value
    private let limits: ClosedRange<Value>
    private let step: Value?
    private let onEditingChanged: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var editing = false

    public init(value: Binding<Value>, in limits: ClosedRange<Value> = 0...1, step: Value? = nil,
                onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self._value = value
        self.limits = limits
        self.step = step
        self.onEditingChanged = onEditingChanged
    }

    private var span: Value { limits.upperBound - limits.lowerBound }
    // Tracks may begin at 15% quality or 100% zoom. VoiceOver reads the
    // displayed amount, independent of the thumb's distance along the track.
    private var spokenValue: String {
        guard value.isFinite else { return "未设置" }
        let actual = min(limits.upperBound, max(limits.lowerBound, value))
        guard let percent = Int(exactly: (Double(actual) * 100).rounded()) else { return "未设置" }
        return "\(percent)%"
    }

    public var body: some View {
        let lower = Double(limits.lowerBound)
        let upper = Double(limits.upperBound)
        let valid = lower.isFinite && upper.isFinite && lower < upper && (upper - lower).isFinite
        let bounds: ClosedRange<Double> = valid ? lower...upper : 0...1
        let amount = Binding<Double>(
            get: { valid && value.isFinite ? min(upper, max(lower, Double(value))) : bounds.lowerBound },
            set: { if enabled && valid { setValue(Value($0)) } }
        )
        Group {
            if let step, step.isFinite, step > 0, Double(step) <= bounds.upperBound - bounds.lowerBound {
                Slider(value: amount, in: bounds, step: Double(step), onEditingChanged: editingChanged)
            } else {
                Slider(value: amount, in: bounds, onEditingChanged: editingChanged)
            }
        }
        .tint(UniColor.link)
        .frame(minWidth: 70, maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        .disabled(!valid)
        .onDisappear { endEditing() }
        .accessibilityValue(Text(spokenValue))
        .accessibilityAdjustableAction { adjustment in
            guard enabled, valid else { return }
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

    private func editingChanged(_ active: Bool) {
        if !active { endEditing() }
        else if !editing { editing = true; onEditingChanged(true) }
    }

    private func endEditing() {
        if editing { editing = false; onEditingChanged(false) }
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
