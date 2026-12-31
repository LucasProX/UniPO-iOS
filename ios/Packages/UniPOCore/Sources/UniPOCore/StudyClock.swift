import Foundation

/// Study terms, deadlines and journal days are defined in the school's time zone.
public enum StudyClock {
    public static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        value.firstWeekday = 2
        return value
    }

    public static func weekday(_ date: Date) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7
    }

    public static func day(_ date: Date) -> String {
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard key.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
              let d = Int(parts[2]), (1000...9999).contains(year),
              let value = calendar.date(from: DateComponents(year: year, month: month, day: d)),
              day(value) == key else { return nil }
        return value
    }

    /// Offer distinct days with the first available quarter-hour in the preferred window.
    public static func suggestions(after now: Date, minutes: Int, lead: Int = 0, preferences: StudyPreferences,
                                   busy: [StudyBlock], limit: Int = 5) -> [Date] {
        guard (15...180).contains(minutes), limit > 0 else { return [] }
        let windows: [(StudyBand, Int, Int)] = [(.morning, 480, 720), (.afternoon, 840, 1080), (.evening, 1140, 1320)]
        let earliest = now.addingTimeInterval(Double(max(10, lead)) * 60)
        let start = calendar.startOfDay(for: earliest)
        var results = [Date]()
        days: for offset in 0..<21 {
            let first = start.addingTimeInterval(Double(offset) * 86400)
            guard (preferences.weekdayMask & (1 << weekday(first))) != 0 else { continue }
            let local = busy.filter { $0.end > first && $0.start < first.addingTimeInterval(86400) }
            for (band, low, high) in windows {
                guard preferences.timeBand == .any || preferences.timeBand == band else { continue }
                for minute in stride(from: low, through: high - minutes, by: 15) {
                    let at = first.addingTimeInterval(Double(minute) * 60)
                    guard at > earliest, !local.contains(where: { $0.overlaps(at, minutes: minutes, buffer: 10) }) else { continue }
                    results.append(at)
                    if results.count == limit { return results }
                    continue days
                }
            }
        }
        return results
    }
}

public struct StudyBlock: Hashable, Identifiable {
    public let id, title: String
    public let start, end: Date

    public init(id: String, title: String, start: Date, minutes: Int) {
        self.id = id
        self.title = title
        self.start = start
        self.end = start.addingTimeInterval(Double(minutes) * 60)
    }

    public func overlaps(_ at: Date, minutes: Int, buffer: Int = 0) -> Bool {
        start < at.addingTimeInterval((Double(minutes) + Double(buffer)) * 60)
            && end > at.addingTimeInterval(-Double(buffer) * 60)
    }
}
