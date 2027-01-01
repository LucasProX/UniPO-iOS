import SwiftUI
import Foundation
import UniPOCore

/// A long choice reads like a single row. The next page keeps the current
/// item visible, and filters long rosters locally without a request per letter.
public struct UniSelectionField<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let choices: [(Value, String)]
    private let compact: Bool
    private let inline: Bool
    private let isEnabled: (Value) -> Bool
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(_ title: String, selection: Binding<Value>, _ choices: [(Value, String)], compact: Bool = false,
                inline: Bool = false, isEnabled: @escaping (Value) -> Bool = { _ in true }) {
        self.title = title
        self._selection = selection
        self.choices = choices
        self.compact = compact
        self.inline = inline
        self.isEnabled = isEnabled
    }

    public init(_ title: String, selection: Binding<Value>, values: [Value], compact: Bool = false,
                inline: Bool = false, isEnabled: @escaping (Value) -> Bool = { _ in true },
                label: (Value) -> String) {
        self.init(title, selection: selection, values.map { ($0, label($0)) }, compact: compact,
                  inline: inline, isEnabled: isEnabled)
    }

    private var summary: String {
        choices.first { $0.0 == selection }?.1 ?? (choices.isEmpty ? "暂无选项" : "请选择")
    }

    public var body: some View {
        if inline {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(reduced ? nil : UniMotion.change) { expanded.toggle() }
                } label: { summaryRow }
                .buttonStyle(TactileButton(scale: 0.985)).disabled(choices.isEmpty)
                .accessibilityLabel(title).accessibilityValue(summary + (expanded ? "，已展开" : "，已收起"))
                if expanded {
                    ForEach(choices.indices, id: \.self) { index in
                        let item = choices[index]
                        UniOptionLine(label: item.1, active: selection == item.0) {
                            guard isEnabled(item.0) else { return }
                            withAnimation(reduced ? nil : UniMotion.change) { expanded = false }
                            if selection != item.0 { selection = item.0 }
                        }.disabled(!isEnabled(item.0))
                    }
                }
            }
        } else {
            UniNavigationLink {
                UniOptionsPage(title: title, selection: $selection, choices: choices, isEnabled: isEnabled)
            } label: { summaryRow }
            .buttonStyle(TactileButton(scale: 0.985)).disabled(choices.isEmpty)
            .accessibilityLabel(title).accessibilityValue(summary)
        }
    }

    @ViewBuilder private var summaryRow: some View {
            if compact {
                HStack(spacing: 6) {
                    selectedText
                    Image(systemName: inline ? (expanded ? "chevron.up" : "chevron.down") : "chevron.forward").uniFont(11, weight: .medium)
                        .foregroundStyle(UniColor.secondary).accessibilityHidden(true)
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        heading.fixedSize()
                        Spacer(minLength: 0)
                        selectedText.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) { heading; selectedText }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
    }

    private var heading: some View {
        Text(title).uniFont(15).foregroundStyle(UniColor.ink).multilineTextAlignment(.leading)
    }

    private var selectedText: some View {
        HStack(spacing: 6) {
            Text(summary).uniFont(15, weight: .medium).multilineTextAlignment(.leading)
                .foregroundStyle(UniColor.link).fixedSize(horizontal: false, vertical: true)
            if inline && !compact {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .uniFont(11, weight: .medium).foregroundStyle(UniColor.secondary).accessibilityHidden(true)
            }
        }
    }
}

private struct UniOptionsPage<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]
    let isEnabled: (Value) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isEnabled) private var enabled
    @State private var query = ""

    var body: some View {
        let searchable = choices.count > 12
        let key = searchable ? query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let rows = choices.indices.filter { key.isEmpty || choices[$0].1.localizedCaseInsensitiveContains(key) }
        VStack(spacing: 0) {
            if searchable {
                UniSearchField(text: $query, prompt: "搜索" + title)
                    .padding(.horizontal, 16).padding(.vertical, 7)
                    .background(UniColor.surface)
            }
            if rows.isEmpty {
                Text(choices.isEmpty ? "暂无可选内容" : "没有匹配项，换个关键词试试")
                    .uniFont(15).foregroundStyle(UniColor.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(rows, id: \.self) { index in
                                option(choices[index]).id(index)
                            }
                        }
                        .padding(6).uniGroupedSurface()
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .frame(maxWidth: 660).frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onAppear {
                        if let active = rows.first(where: { choices[$0].0 == selection }) {
                            reader.scrollTo(active, anchor: .center)
                        }
                    }
                    .onChange(of: key) { _, _ in
                        if let first = rows.first { reader.scrollTo(first, anchor: .top) }
                    }
                }
            }
        }
        .background(UniColor.paper)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private func option(_ item: (Value, String)) -> some View {
        let active = item.0 == selection
        return UniOptionLine(label: item.1, active: active, inset: true) {
            guard enabled, isEnabled(item.0), choices.contains(where: { $0.0 == item.0 }) else { return }
            if !active { selection = item.0 }
            dismiss()
        }.disabled(!isEnabled(item.0))
    }
}

private struct UniOptionLine: View {
    let label: String
    let active: Bool
    var inset = false
    let onChoose: () -> Void
    var body: some View {
        Button(action: onChoose) {
            HStack(spacing: 14) {
                Text(label).uniFont(16, weight: active ? .semibold : .regular)
                    .foregroundStyle(active ? UniColor.link : UniColor.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if active {
                    Image(systemName: inset ? "checkmark.circle.fill" : "checkmark").uniFont(inset ? 20 : 16, weight: .semibold)
                        .foregroundStyle(UniColor.link).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, inset ? 12 : 0)
            .padding(.vertical, 12).frame(minHeight: 52)
            .background(inset && active ? UniColor.link.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !inset { UniInsetRule() }
            }
        }
        .buttonStyle(TactileButton(scale: 0.99))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Fast adjustments, including press-and-hold and VoiceOver swipe adjustment.
public struct UniCounter: View {
    private let title: String
    private let unit: String
    @Binding private var value: Int
    private let limits: ClosedRange<Int>
    private let step: Int
    @State private var currentDirection = 0
    @State private var downAt: TimeInterval?
    @State private var gear = 1
    @State private var feedback = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size

    public init(_ title: String, unit: String = "", value: Binding<Int>, in limits: ClosedRange<Int>, step: Int = 1) {
        self.title = title
        self.unit = unit
        self._value = value
        self.limits = limits
        self.step = max(1, step)
    }

    public var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(title).uniFont(15).foregroundStyle(UniColor.ink)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                if expanded {
                    adjuster(-1)
                        .transition(reduced ? .identity : .scale(scale: 0.65, anchor: .trailing).combined(with: .opacity))
                }
                if value != 0 || expanded || limits.upperBound == 0 {
                    HStack(spacing: 3) {
                        Text("\(value)").uniFont(15, weight: .semibold).monospacedDigit()
                            .foregroundStyle(UniColor.ink)
                            .contentTransition(reduced ? .identity : .numericText(value: Double(value)))
                        if !unit.isEmpty {
                            Text(unit).uniFont(12, weight: .medium).foregroundStyle(UniColor.secondary)
                        }
                    }
                    .frame(minWidth: 28).padding(.leading, expanded ? 0 : 14)
                    .transition(reduced ? .identity : .opacity)
                }
                adjuster(1)
            }
            .fixedSize()
            .background(UniColor.link.opacity(0.075), in: Capsule())
            .animation(reduced ? nil : UniMotion.settle, value: expanded)
            .animation(reduced ? nil : UniMotion.feedback, value: value)
            .overlay(alignment: .top) {
                if gear > 1 && currentDirection != 0 {
                    Text("×\(gear)").font(.caption2.weight(.bold)).monospacedDigit()
                        .foregroundStyle(UniColor.actionInk).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(UniColor.actionFill, in: Capsule()).fixedSize()
                        .offset(y: -10)
                        .transition(reduced ? .identity : .scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .animation(reduced ? nil : UniMotion.release, value: gear)
            .sensoryFeedback(.selection, trigger: feedback)
        }
        .onChange(of: phase) { _, now in if now != .active { endPress() } }
        .onChange(of: enabled) { _, now in if !now { endPress() } }
        .onDisappear { endPress() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text("\(value) " + unit))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(1)
            case .decrement: change(-1)
            @unknown default: break
            }
        }
    }

    private var expanded: Bool { value > limits.lowerBound || limits.lowerBound < 0 }

    private func endPress() {
        downAt = nil
        currentDirection = 0
        gear = 1
    }

    private func change(_ direction: Int, repeating: Bool = false) {
        guard enabled, phase == .active else { return }
        let held = repeating && direction == currentDirection
        let elapsed = held ? downAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0 : 0
        let rate = HeldStep.multiplier(at: elapsed, step: step, in: limits)
        let next = HeldStep.next(value, direction: direction, step: step, multiplier: rate, in: limits)
        guard value != next else { return }
        // Do not vibrate at the full repeat rate. Give landmarks at each gear and bound.
        if elapsed < 0.35 || rate != gear || next == limits.lowerBound || next == limits.upperBound {
            feedback &+= 1
        }
        gear = rate
        value = next
        if next == limits.lowerBound || next == limits.upperBound { endPress() }
    }

    private func adjuster(_ direction: Int) -> some View {
        Button { change(direction, repeating: true) } label: {
            ZStack {
                Circle().fill(direction > 0 && !expanded ? UniColor.actionFill : Color.clear)
                    .frame(width: 38, height: 38)
                Capsule().frame(width: 14, height: 1.8)
                if direction > 0 { Capsule().frame(width: 1.8, height: 14) }
            }
            .frame(width: 44, height: 44).contentShape(Rectangle())
            .foregroundStyle(direction > 0 && !expanded ? UniColor.actionInk : UniColor.link)
        }
        .buttonStyle(CounterPress { pressed in
            if pressed {
                currentDirection = direction
                downAt = ProcessInfo.processInfo.systemUptime
                gear = 1
            } else if currentDirection == direction { endPress() }
        })
        .buttonRepeatBehavior(.enabled)
        .disabled(direction > 0 ? value >= limits.upperBound : value <= limits.lowerBound)
        .accessibilityLabel(direction > 0 ? "增加" : "减少")
    }
}

/// Observe the system Button press. No long-press recognizer competes with
/// a scrolling form, and a cancelled hold cannot keep a timer alive.
private struct CounterPress: ButtonStyle {
    let report: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.42)
            .scaleEffect(reduced || !configuration.isPressed ? 1 : 0.9)
            .animation(reduced ? nil : (configuration.isPressed ? UniMotion.press : UniMotion.release),
                       value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in report(enabled && pressed) }
            .onDisappear { report(false) }
    }
}
