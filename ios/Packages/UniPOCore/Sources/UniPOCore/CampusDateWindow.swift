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
        guard (0...23).contains(hour), (0...59).contains(minute),
              let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0,
                                            of: day, matchingPolicy: .strict),
              calendar.isDate(candidate, inSameDayAs: day) else { return nil }
        let result = clamp(candidate)
        // A bound can lie part way through a minute. Do not jump to any other
        // displayed minute when an out-of-range value is tapped.
        return calendar.isDate(result, equalTo: candidate, toGranularity: .minute) ? result : nil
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
