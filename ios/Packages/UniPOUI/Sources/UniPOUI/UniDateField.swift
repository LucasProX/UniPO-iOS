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

/// A private wheel draft. Changes stay local until "完成", so opening a date
/// never writes to the enclosing draft, triggers reminders or moves a semester.
public struct UniDateField: View {
    private let title: String
    @Binding private var selection: Date
    private let range: ClosedRange<Date>
    private let parts: UniDateParts
    private let compact: Bool
    @Environment(\.timeZone) private var zone
    @Environment(\.isEnabled) private var enabled
    @Environment(\.scenePhase) private var phase
    @State private var editing = false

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
        Button {
            guard enabled, phase == .active, !editing else { return }
            editing = true
        } label: {
            if compact {
                Text(summary).uniFont(15, weight: .medium).monospacedDigit().foregroundStyle(UniColor.ink)
                    .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
                    .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            } else {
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
        .buttonStyle(TactileButton(scale: 0.985))
        .accessibilityLabel(title).accessibilityValue(summary)
        .accessibilityHint("打开滚轮选择，完成后生效")
        .uniCommandLayer($editing, kind: .wheel) {
            UniDatePopup(title: title, selection: $selection, window: window, parts: parts,
                         allowed: enabled && phase == .active)
        }
        .onChange(of: zone) { _, _ in editing = false }
    }

    private func value(_ summary: String) -> some View {
        HStack(spacing: 7) {
            Text(summary).uniFont(15, weight: .medium).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(UniColor.ink)
            Image(systemName: parts.contains(.date) ? "calendar" : "clock")
                .font(.footnote.weight(.medium)).foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
        }
    }
}

private struct UniDatePopup: View {
    let title: String
    let window: CampusDateWindow
    let parts: UniDateParts
    let allowed: Bool
    @Binding private var selection: Date
    @State private var original: Date
    @State private var draft: Date
    @State private var preferredDay: Int
    @State private var preferredClock: Date
    @State private var choosingDate: Bool
    @State private var invalidLocalTime = false
    @State private var wheelDrags: Set<UUID> = []
    @State private var opened = false
    @State private var closing = false
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.acceptMenuChoice) private var complete
    @AccessibilityFocusState private var reading: Bool

    init(title: String, selection: Binding<Date>, window: CampusDateWindow, parts: UniDateParts, allowed: Bool) {
        self.title = title
        self.window = window
        self.parts = parts
        self.allowed = allowed
        _selection = selection
        let value = selection.wrappedValue
        let start = window.clamp(value)
        _original = State(initialValue: value)
        _draft = State(initialValue: start)
        _preferredDay = State(initialValue: window.calendar.component(.day, from: start))
        _preferredClock = State(initialValue: start)
        _choosingDate = State(initialValue: parts.contains(.date))
    }

    private var valid: Bool { allowed && original == selection && window.bounds.contains(draft) }
    private var mayFinish: Bool {
        opened && !closing && valid && !invalidLocalTime && wheelDrags.isEmpty
    }
    private var combined: Bool { parts.contains(.date) && parts.contains(.hourAndMinute) }
    private var zoneName: String {
        let zone = window.calendar.timeZone
        if zone.identifier == "Asia/Shanghai" || zone.identifier == "Asia/Chongqing" { return "北京时间" }
        return zone.localizedName(for: .shortGeneric, locale: .current) ?? zone.identifier
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                UniColor.artInk.opacity(opened ? 0.31 : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { close(save: false) }
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    heading
                    ViewThatFits(in: .vertical) {
                        editor.fixedSize(horizontal: false, vertical: true)
                        ScrollView { editor }.scrollBounceBehavior(.basedOnSize)
                    }
                }
                .frame(maxWidth: 520)
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                        .fill(UniColor.surface).ignoresSafeArea(edges: .bottom)
                }
                .contentShape(Rectangle())
                .offset(y: reduced ? 0 : (opened ? drag : proxy.size.height + proxy.safeAreaInsets.bottom))
                .animation(reduced ? nil : UniMotion.release, value: drag == 0)
                .opacity(reduced && !opened ? 0 : 1)
                .allowsHitTesting(opened && !closing)
                // UniCommandLayer isolates this hosted view for VoiceOver.
                // The wheel itself is an adjustable control, not an alert.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("time.popup")
                .accessibilityAction(.escape) { close(save: false) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear {
            withAnimation(reduced ? nil : UniMotion.transition) { opened = true }
            reading = true
        }
        .onDisappear { wheelDrags.removeAll() }
    }

    private var heading: some View {
        VStack(spacing: 0) {
            Capsule().fill(UniColor.tertiary.opacity(0.33)).frame(width: 35, height: 4)
                .frame(maxWidth: .infinity, minHeight: 24).accessibilityHidden(true)
            HStack(spacing: 8) {
                Button("取消") { close(save: false) }
                    .foregroundStyle(UniColor.secondary)
                    .frame(minWidth: 48, minHeight: 44)
                    .accessibilityIdentifier("time.cancel")
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize { label }
                Spacer(minLength: 0)
                Button("完成") {
                    guard mayFinish else { return }
                    close(save: true)
                }
                .foregroundStyle(UniColor.ink)
                .fontWeight(.semibold)
                .frame(minWidth: 48, minHeight: 44)
                .disabled(!mayFinish)
                .accessibilityIdentifier("time.done")
            }
            .buttonStyle(TactileButton())
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 10)
                .updating($drag) { value, amount, _ in amount = max(0, value.translation.height) }
                .onEnded { value in
                    if value.translation.height > 72 ||
                        (value.translation.height > 22 && value.predictedEndTranslation.height > 150) {
                        close(save: false)
                    }
                }
        )
    }

    private var label: some View {
        Text(title).font(.headline).foregroundStyle(UniColor.ink).multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader).accessibilityFocused($reading)
    }

    private var editor: some View {
        VStack(spacing: 12) {
            if typeSize.isAccessibilitySize { label }
            if combined {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                layout {
                    segment(day: true, name: "日期", value: window.dayLabel(draft))
                    segment(day: false, name: "时间", value: window.clock(draft))
                }
                .padding(4)
                .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .padding(.horizontal, 18)
            }
            UniTimeWheel(draft: $draft, window: window, active: allowed && !closing, choosingDate: choosingDate,
                         preserveTime: parts.contains(.hourAndMinute), preferredDay: $preferredDay,
                         preferredClock: $preferredClock, invalidTime: $invalidLocalTime, drags: $wheelDrags)
            if invalidLocalTime {
                Text("当天没有原来的当地时间，请重新选择时刻。")
                    .font(.footnote).foregroundStyle(UniColor.danger)
            } else if !valid {
                Text("编辑条件或时间已变动，请取消后重新选择。")
                    .font(.footnote).foregroundStyle(UniColor.danger)
            } else {
                let day = parts.contains(.date) ? window.dayLabel(draft, weekday: true) : ""
                let zone = parts.contains(.hourAndMinute) ? zoneName : ""
                Text([day, zone].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.footnote).foregroundStyle(UniColor.secondary).monospacedDigit()
            }
        }
        .multilineTextAlignment(.center)
        .padding(.top, 3).padding(.bottom, 19)
    }

    private func segment(day: Bool, name: String, value: String) -> some View {
        let selected = day == choosingDate
        return Button {
            guard !selected, wheelDrags.isEmpty, !closing else { return }
            withAnimation(reduced ? nil : UniMotion.feedback) { choosingDate = day }
        } label: {
            HStack(spacing: 7) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: day ? "calendar" : "clock").font(.footnote.weight(.medium))
                }
                Text(verbatim: value).font(.subheadline.weight(selected ? .semibold : .regular)).monospacedDigit()
            }
            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).fill(UniColor.surface)
                        .shadow(color: .black.opacity(0.055), radius: 4, y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton())
        .accessibilityLabel(name).accessibilityValue(value)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(day ? "time.date.tab" : "time.clock.tab")
        .disabled(!wheelDrags.isEmpty)
    }

    private func close(save: Bool) {
        guard !closing, opened, allowed, !save || mayFinish else { return }
        let chosen = draft
        closing = true
        withAnimation(reduced ? nil : UniMotion.fold) { opened = false } completion: {
            complete {
                guard save, allowed, selection == original, window.bounds.contains(chosen) else { return }
                selection = chosen
            }
        }
    }
}

/// The planner's always-visible calendar is a browsing filter. Date input
/// fields use the transactional wheel above.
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
