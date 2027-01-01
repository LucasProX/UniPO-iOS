import Foundation

/// Calendar arithmetic for date inputs. All comparisons are absolute dates.
/// The visible civil day is calculated in the caller's zone, never by adding 86,400 seconds.
public struct CampusDateWindow {
    public let calendar: Calendar
    public let bounds: ClosedRange<Date>

    public init(zone: TimeZone, bounds: ClosedRange<Date> = Date.distantPast...Date.distantFuture) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        self.calendar = calendar
        self.bounds = bounds
    }

    public func clamp(_ date: Date) -> Date {
        min(bounds.upperBound, max(date, bounds.lowerBound))
    }

    public func startOfMonth(_ date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    public func month(_ offset: Int, from date: Date) -> Date? {
        guard let candidate = calendar.date(byAdding: .month, value: offset, to: startOfMonth(date)),
              let span = calendar.dateInterval(of: .month, for: candidate),
              span.end > bounds.lowerBound, span.start <= bounds.upperBound else { return nil }
        return span.start
    }

    /// Pads complete Monday-first weeks without exposing dates from the next month.
    public func weeks(in date: Date) -> [[Date?]] {
        let first = startOfMonth(date)
        guard let days = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let leading = (calendar.component(.weekday, from: first) + 5) % 7
        return (0..<((leading + days.count + 6) / 7)).map { row in
            (0..<7).map { column -> Date? in
                let offset = row * 7 + column - leading
                guard (0..<days.count).contains(offset) else { return nil }
                return calendar.date(byAdding: .day, value: offset, to: first)
            }
        }
    }

    public func permits(day: Date) -> Bool {
        guard let span = calendar.dateInterval(of: .day, for: day) else { return false }
        return span.end > bounds.lowerBound && span.start <= bounds.upperBound
    }

    /// Each drum depends on the preceding drums. Compare civil components in
    /// the business time zone, including a final day that ends at midnight.
    public var years: ClosedRange<Int> {
        let lower = calendar.component(.year, from: bounds.lowerBound)
        let upper = calendar.component(.year, from: bounds.upperBound)
        return lower...max(lower, upper)
    }

    public func months(in year: Int) -> [Int] {
        guard years.contains(year) else { return [] }
        let lower = calendar.dateComponents([.year, .month], from: bounds.lowerBound)
        let upper = calendar.dateComponents([.year, .month], from: bounds.upperBound)
        let first = lower.year == year ? lower.month ?? 1 : 1
        let last = upper.year == year ? upper.month ?? 12 : 12
        return first <= last ? Array(first...last) : []
    }

    public func days(in year: Int, month: Int) -> [Int] {
        guard months(in: year).contains(month),
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        return range.filter { civilDay(year: year, month: month, day: $0) != nil }
    }

    private func civilDay(year: Int, month: Int, day: Int) -> Date? {
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              permits(day: date) else { return nil }
        // Some zones skip a whole calendar day. Foundation may normalize an
        // impossible date to the following day, which cannot be a second row.
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard parts.year == year, parts.month == month, parts.day == day else { return nil }
        return date
    }

    /// Preserve the intended day while a month or year is spinning past a
    /// shorter month. The caller restores the local clock separately.
    public func wheelDay(year: Int, month: Int, day: Int) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day),
              let validMonth = months(in: year).min(by: { abs($0 - month) < abs($1 - month) }) else { return nil }
        if let exact = civilDay(year: year, month: validMonth, day: day) { return exact }
        guard let validDay = days(in: year, month: validMonth).min(by: { abs($0 - day) < abs($1 - day) }) else { return nil }
        return civilDay(year: year, month: validMonth, day: validDay)
    }

    /// Keep the chosen local time. On a boundary day, stay inside the permitted
    /// part of the day. Reject a DST gap rather than silently moving the clock.
    public func choosing(day: Date, preserving value: Date) -> Date? {
        guard permits(day: day) else { return nil }
        if calendar.isDate(day, inSameDayAs: value) { return clamp(value) }
        let parts = calendar.dateComponents([.hour, .minute, .second], from: value)
        guard let hour = parts.hour, let minute = parts.minute, let second = parts.second,
              let candidate = calendar.date(bySettingHour: hour, minute: minute, second: second,
                                            of: day, matchingPolicy: .strict),
              calendar.isDate(candidate, inSameDayAs: day) else { return nil }
        return clamp(candidate)
    }

    public func choosing(hour: Int, minute: Int, on day: Date) -> Date? {
        guard (0...23).contains(hour), (0...59).contains(minute), permits(day: day) else { return nil }
        func candidate(_ policy: Calendar.RepeatedTimePolicy) -> Date? {
            guard let stamp = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                            matchingPolicy: .strict, repeatedTimePolicy: policy),
                  calendar.isDate(stamp, inSameDayAs: day) else { return nil }
            let result = clamp(stamp)
            // A bound can lie part way through a minute. Do not jump to any
            // other displayed minute when an out-of-range value is tapped.
            return calendar.isDate(result, equalTo: stamp, toGranularity: .minute) ? result : nil
        }
        let first = candidate(.first)
        guard let span = calendar.dateInterval(of: .day, for: day), span.duration > 86400 else { return first }
        // During a fall-back hour the first occurrence may be out of bounds.
        if let last = candidate(.last), first == nil ||
            calendar.timeZone.secondsFromGMT(for: last) == calendar.timeZone.secondsFromGMT(for: day) {
            return last
        }
        return first
    }

    public func choosing(hour: Int, on day: Date) -> Date? {
        guard (0...23).contains(hour) else { return nil }
        let minute = calendar.component(.minute, from: day)
        if let exact = choosing(hour: hour, minute: minute, on: day) { return exact }
        // A partially available hour should remain selectable even if the
        // previously selected minute does not fit.
        for bound in [bounds.lowerBound, bounds.upperBound]
            where calendar.isDate(bound, inSameDayAs: day) && calendar.component(.hour, from: bound) == hour {
            return bound
        }
        return nil
    }
}
