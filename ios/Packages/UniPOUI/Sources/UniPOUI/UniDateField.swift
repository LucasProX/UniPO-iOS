import Foundation
import SwiftUI
import UniPOCore

public struct UniDateParts: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let date = UniDateParts(rawValue: 1)
    public static let hourAndMinute = UniDateParts(rawValue: 2)
}

private extension CampusDateWindow {
    func clock(_ value: Date) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: value), calendar.component(.minute, from: value))
    }

    func dayLabel(_ date: Date, weekday: Bool = false) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let fmt = "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日"
        guard weekday, let n = parts.weekday else { return fmt }
        return fmt + "  周" + ["日","一","二","三","四","五","六"][n - 1]
    }

    func label(_ date: Date, _ parts: UniDateParts) -> String {
        var pieces = [String]()
        if parts.contains(.date) { pieces.append(dayLabel(date)) }
        if parts.contains(.hourAndMinute) { pieces.append(clock(date)) }
        return pieces.joined(separator: "  ")
    }
}

/// A full-page edit session. Changes stay local until "完成", so opening a date
/// never writes to the enclosing draft, triggers reminders or moves a semester.
public struct UniDateField: View {
    private let title: String
    @Binding private var selection: Date
    private let range: ClosedRange<Date>
    private let parts: UniDateParts
    private let compact: Bool
    @Environment(\.timeZone) private var zone
    @Environment(\.isEnabled) private var enabled
    @State private var compactEditor = false

    public init(_ title: String, selection: Binding<Date>,
                in range: ClosedRange<Date> = Date.distantPast...Date.distantFuture,
                displayedComponents: UniDateParts = [.date, .hourAndMinute], compact: Bool = false) {
        self.title = title
        self._selection = selection
        self.range = range
        self.parts = displayedComponents
        self.compact = compact
    }

    public init(_ title: String, selection: Binding<Date>, in range: PartialRangeThrough<Date>,
                displayedComponents: UniDateParts = [.date, .hourAndMinute]) {
        self.init(title, selection: selection, in: Date.distantPast...range.upperBound,
                  displayedComponents: displayedComponents)
    }

    public init(_ title: String, selection: Binding<Date>, in range: PartialRangeFrom<Date>,
                displayedComponents: UniDateParts = [.date, .hourAndMinute]) {
        self.init(title, selection: selection, in: range.lowerBound...Date.distantFuture,
                  displayedComponents: displayedComponents)
    }

    public var body: some View {
        let window = CampusDateWindow(zone: zone, bounds: range)
        let summary = window.label(selection, parts)
        Group {
            if compact {
                // Two independent times share one row. Placing two NavigationLinks
                // in a List row gives the entire row a single, ambiguous hit target.
                Button { compactEditor = true } label: {
                    Text(summary).uniFont(15, weight: .medium).monospacedDigit().foregroundStyle(UniColor.link)
                        .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
                        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .fullScreenCover(isPresented: $compactEditor) {
                    NavigationStack { editor(window) }
                }
            } else {
                UniNavigationLink {
                    editor(window)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Text(title).fixedSize()
                            Spacer(minLength: 0)
                            value(summary).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title)
                            value(summary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .uniFont(15).foregroundStyle(UniColor.ink).multilineTextAlignment(.leading)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }
        .buttonStyle(TactileButton(scale: 0.985))
        .accessibilityLabel(title).accessibilityValue(summary)
    }

    private func editor(_ window: CampusDateWindow) -> some View {
        UniDatePage(title: title, selection: $selection, window: window, parts: parts,
                    allowed: enabled, modal: compact)
    }

    private func value(_ summary: String) -> some View {
        HStack(spacing: 6) {
            Text(summary).uniFont(15, weight: .medium).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(UniColor.link)
    }
}

private enum DatePanel: Hashable { case day, hour, minute }

private struct UniDatePage: View {
    let title: String
    let window: CampusDateWindow
    let parts: UniDateParts
    let allowed: Bool
    let modal: Bool
    @Binding private var selection: Date
    @State private var original: Date
    @State private var draft: Date
    @State private var panel: DatePanel
    @State private var gridTime = false
    @State private var invalidLocalTime = false
    @State private var wheelDrags: Set<UUID> = []
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(title: String, selection: Binding<Date>, window: CampusDateWindow, parts: UniDateParts,
         allowed: Bool, modal: Bool) {
        self.title = title
        self.window = window
        self.parts = parts
        self.allowed = allowed
        self.modal = modal
        _selection = selection
        let value = selection.wrappedValue
        _original = State(initialValue: value)
        _draft = State(initialValue: window.clamp(value))
        _panel = State(initialValue: parts.contains(.date) ? .day : .hour)
    }

    private var tabs: [(DatePanel, String)] {
        var options = [(DatePanel, String)]()
        if parts.contains(.date) { options.append((.day, "日期")) }
        if parts.contains(.hourAndMinute) {
            options.append((.hour, gridTime ? "小时" : "时间"))
            if gridTime { options.append((.minute, "分钟")) }
        }
        return options
    }

    private var valid: Bool { allowed && original == selection && window.bounds.contains(draft) }
    private var usingWheel: Bool { panel != .day && !gridTime && phase == .active }
    private var mayFinish: Bool { valid && !invalidLocalTime && phase == .active && wheelDrags.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if tabs.count > 1 {
                UniChoiceBar("编辑时间", selection: $panel, tabs).padding(.horizontal, 16)
            }
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        heading.id("start")
                        if panel == .day {
                            UniMonthCalendar(selection: $draft, window: window,
                                             preserveTime: parts.contains(.hourAndMinute),
                                             invalidTime: $invalidLocalTime)
                        } else {
                            if gridTime {
                                digits
                            } else {
                                UniTimeWheel(draft: $draft, window: window, invalidTime: $invalidLocalTime,
                                             drags: $wheelDrags)
                            }
                            Button {
                                withAnimation(reduced ? nil : UniMotion.change) {
                                    panel = .hour
                                    gridTime.toggle()
                                }
                            } label: {
                                Label(gridTime ? "滚动选择" : "点选时分", systemImage: gridTime ? "clock" : "square.grid.3x3")
                                    .uniFont(14, weight: .medium).foregroundStyle(UniColor.link)
                                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButton())
                        }
                    }
                    .padding(.top, 20).padding(.bottom, 24)
                    .animation(reduced ? nil : UniMotion.change, value: panel)
                }
                .onChange(of: panel) { _, _ in scroller.scrollTo("start", anchor: .top) }
            }
            if invalidLocalTime {
                Text("所选日期没有这个当地时间。请先调整时刻，再选日期。")
                    .uniFont(14).foregroundStyle(UniColor.danger).padding(12)
            } else if !valid {
                Text("时间或编辑条件已变动，请返回后重新选择。")
                    .uniFont(14).foregroundStyle(UniColor.danger).padding(12)
            }
        }
        .background(UniColor.surface)
        // A wheel may still be decelerating during a panel transition. Retire
        // both gestures before any late delegate event can write the draft.
        .onChange(of: usingWheel) { _, visible in
            if !visible { wheelDrags.removeAll() }
        }
        .onDisappear { wheelDrags.removeAll() }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if modal {
                UniTopItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            UniTopItem(placement: .confirmationAction) {
                Button("完成") {
                    guard mayFinish else { return }
                    selection = draft
                    dismiss()
                }.disabled(!mayFinish)
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            if parts.contains(.date) {
                Text(window.dayLabel(draft, weekday: true))
                    .uniFont(parts.contains(.hourAndMinute) ? 16 : 22, weight: .semibold)
            }
            if parts.contains(.hourAndMinute) {
                HStack(spacing: 2) {
                    timeUnit(.hour, .hour, "时")
                    Text("∶").uniFont(29, weight: .medium).foregroundStyle(UniColor.tertiary)
                    timeUnit(.minute, .minute, "分")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(UniColor.ink).padding(.horizontal, 21)
    }

    private func timeUnit(_ part: DatePanel, _ component: Calendar.Component, _ suffix: String) -> some View {
        let n = window.calendar.component(component, from: draft)
        return Button { panel = gridTime ? part : .hour } label: {
            Text(String(format: "%02d", n)).uniFont(36, weight: .semibold)
                .monospacedDigit()
                .contentTransition(reduced ? .identity : .numericText(value: Double(n)))
                .animation(reduced ? nil : UniMotion.feedback, value: n)
                .foregroundStyle((panel == part || (!gridTime && panel != .day)) ? UniColor.link : UniColor.ink)
                .frame(minWidth: 48, minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton()).accessibilityLabel("\(n)\(suffix)")
        .accessibilityAddTraits(panel == part ? .isSelected : [])
    }

    private var digits: some View {
        let hours = panel == .hour
        let selected = window.calendar.component(hours ? .hour : .minute, from: draft)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 75 : 51), spacing: 6)],
                         spacing: 7) {
            ForEach(0..<(hours ? 24 : 60), id: \.self) { n in
                digit(n, selected: selected == n, hours: hours)
            }
        }
        .id(panel).padding(.horizontal, 16)
    }

    private func digit(_ n: Int, selected: Bool, hours: Bool) -> some View {
        let result = hours ? window.choosing(hour: n, on: draft)
            : window.choosing(hour: window.calendar.component(.hour, from: draft), minute: n, on: draft)
        return Button {
            guard let result else { return }
            invalidLocalTime = false
            draft = result
            if hours { panel = .minute }
        } label: {
            Text(String(format: "%02d", n)).uniFont(16, weight: selected ? .semibold : .regular)
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 45)
                .foregroundStyle(selected ? UniColor.actionInk : UniColor.ink)
                .background(selected ? UniColor.actionFill : UniColor.paper, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(TactileButton()).disabled(result == nil)
        .accessibilityLabel("\(n)" + (hours ? "时" : "分"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The same calendar can live in the planner as a persistent filter, or in a
/// date editor with a temporary draft. Month arrows never change the selection.
public struct UniMonthCalendar: View {
    @Binding private var selection: Date
    @Environment(\.timeZone) private var zone
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page: Date?
    @State private var choosingMonth = false
    private let supplied: CampusDateWindow?
    private let preserveTime: Bool
    @Binding private var invalidTime: Bool
    private var window: CampusDateWindow { supplied ?? CampusDateWindow(zone: zone) }

    public init(selection: Binding<Date>, window: CampusDateWindow? = nil,
                preserveTime: Bool = false, invalidTime: Binding<Bool> = .constant(false)) {
        self._selection = selection
        self.supplied = window
        self.preserveTime = preserveTime
        self._invalidTime = invalidTime
    }

    private var visible: Date { window.startOfMonth(page ?? selection) }
    private var heading: String {
        let year = window.calendar.component(.year, from: visible)
        let month = window.calendar.component(.month, from: visible)
        return choosingMonth ? "\(year)年" : "\(year)年\(month)月"
    }

    public var body: some View {
        VStack(spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    caption.fixedSize()
                    Spacer(minLength: 0)
                    controls.fixedSize()
                }
                VStack(alignment: .leading, spacing: 0) { caption; controls }
            }.padding(.horizontal, 10)
            if choosingMonth {
                months
            } else if typeSize.isAccessibilitySize {
                largeDays
            } else {
                days
            }
        }
        .padding(.horizontal, 5)
        .onChange(of: selection) { _, new in page = window.startOfMonth(new) }
        .animation(reduced ? nil : UniMotion.change, value: choosingMonth)
        .animation(reduced ? nil : UniMotion.change, value: visible)
        .animation(reduced ? nil : UniMotion.feedback, value: selection)
    }

    private var caption: some View {
        Button { choosingMonth.toggle() } label: {
            HStack(spacing: 6) {
                Text(heading).uniFont(17, weight: .semibold)
                Image(systemName: "chevron.down").uniFont(11, weight: .semibold)
                    .rotationEffect(.degrees(choosingMonth ? 180 : 0))
            }
            .frame(minHeight: 44).foregroundStyle(UniColor.ink)
        }
        .buttonStyle(TactileButton())
        .accessibilityHint(choosingMonth ? "返回日历" : "切换年份和月份")
    }

    private var controls: some View {
        HStack(spacing: 0) {
            let today = Date()
            if window.permits(day: today) {
                Button("今天") {
                    choose(today)
                    choosingMonth = false
                }
                .uniFont(14, weight: .medium)
                .frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(UniColor.link).buttonStyle(TactileButton())
            }
            arrow(-1)
            arrow(1)
        }
    }

    private func arrow(_ direction: Int) -> some View {
        let next = destination(direction)
        return Button {
            if let next { page = next }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .uniFont(14, weight: .semibold).foregroundStyle(UniColor.inkSoft)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton()).disabled(next == nil)
        .accessibilityLabel((direction < 0 ? "上一" : "下一") + (choosingMonth ? "年" : "月"))
    }

    private func destination(_ direction: Int) -> Date? {
        if !choosingMonth { return window.month(direction, from: visible) }
        let month = window.calendar.component(.month, from: visible)
        // A bounded first or last year may contain only a few selectable months.
        let start = direction == 1 ? 13 - month : -month
        return window.month(start, from: visible)
    }

    private var months: some View {
        let thisMonth = window.calendar.component(.month, from: visible)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 102 : 80))],
                         spacing: 10) {
            ForEach(1...12, id: \.self) { n in
                let next = window.month(n - thisMonth, from: visible)
                let on = window.calendar.component(.year, from: selection) == window.calendar.component(.year, from: visible)
                    && n == window.calendar.component(.month, from: selection)
                Button {
                    if let next { page = next; choosingMonth = false }
                } label: {
                    Text("\(n)月").uniFont(16, weight: on ? .semibold : .regular)
                        .foregroundStyle(on ? UniColor.actionInk : UniColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(on ? UniColor.actionFill : UniColor.paper, in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(TactileButton()).disabled(next == nil)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(.horizontal, 10)
    }

    private var days: some View {
        let weeks = window.weeks(in: visible)
        return VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { name in
                    Text(name).uniFont(13).foregroundStyle(UniColor.secondary)
                        .frame(maxWidth: .infinity, minHeight: 35)
                }
            }.accessibilityHidden(true)
            ForEach(weeks.indices, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        if let date = weeks[row][column] { dayCell(date, large: false) }
                        else { Color.clear.frame(maxWidth: .infinity, minHeight: 44).accessibilityHidden(true) }
                    }
                }
            }
        }
    }

    private var largeDays: some View {
        let dates = window.weeks(in: visible).flatMap { $0 }.compactMap { $0 }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 137))], spacing: 9) {
            ForEach(dates, id: \.self) { dayCell($0, large: true) }
        }.padding(.horizontal, 10)
    }

    private func choose(_ date: Date) {
        guard window.permits(day: date) else { return }
        if let next = window.choosing(day: date, preserving: selection) {
            selection = next
        } else if preserveTime {
            invalidTime = true
            return
        } else {
            selection = window.clamp(window.calendar.startOfDay(for: date))
        }
        invalidTime = false
        page = window.startOfMonth(date)
    }

    private func dayCell(_ date: Date, large: Bool) -> some View {
        let on = window.calendar.isDate(date, inSameDayAs: selection)
        let current = window.calendar.isDateInToday(date)
        let day = window.calendar.component(.day, from: date)
        let weekday = ["日","一","二","三","四","五","六"][window.calendar.component(.weekday, from: date) - 1]
        return Button { choose(date) } label: {
            Text(large ? "\(day)日 周\(weekday)" : "\(day)")
                .uniFont(large ? 15 : 16, weight: on || current ? .semibold : .regular)
                .monospacedDigit().foregroundStyle(on ? UniColor.actionInk : current ? UniColor.link : UniColor.ink)
                .frame(maxWidth: large ? .infinity : 42, minHeight: 42)
                .background(on ? UniColor.actionFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: large ? 13 : 21, style: .circular))
                .overlay(alignment: .bottom) {
                    if current && !on { Circle().fill(UniColor.link).frame(width: 4, height: 4).padding(.bottom, 2) }
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton()).disabled(!window.permits(day: date))
        .accessibilityLabel((current ? "今天 " : "") + window.dayLabel(date, weekday: true))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
