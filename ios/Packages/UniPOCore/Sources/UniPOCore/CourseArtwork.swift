import Foundation

/// A shareable week is rebuilt from an allowlist of fields, independently of
/// the signed-in account's name, today, hidden weekends and display scale.
public struct CourseArtwork: Sendable {
    public static let width = 818.0
    public static let rail = 48.0
    public static let letter = 15.0
    public static let base = 82.0
    public static let columns = CourseWindow.columns(width: (width - rail) / 7 - 16, letter: letter)
    public let term: CampusTerm
    public let week: Int
    public let dateRange: String
    public let rows: CourseRowPlan
    public let hasPlaces: Bool
    public let containsLongText: Bool

    public init(term source: CampusTerm, week: Int, includePlaces: Bool) throws {
        guard (1...32).contains(week), week <= source.length else { throw ToolIssue("请选择本学期的周次") }
        try source.validate()
        let courses = source.courses.filter { $0.weeks.contains(week) }.map {
            CampusCourse(name: $0.name, place: includePlaces ? $0.place : "", day: $0.day,
                         first: $0.first, last: $0.last, color: $0.color, weeks: [week])
        }
        guard !courses.isEmpty else { throw ToolIssue("这一周没有可导出的课程") }
        self.week = week
        let monday = source.monday(week)
        let sunday = monday.addingTimeInterval(6 * 86400)
        dateRange = StudyClock.day(monday) + " – " + StudyClock.day(sunday)
        term = CampusTerm(name: "第 \(week) 周", start: source.start, length: source.length,
                          hours: source.hours, courses: courses)
        rows = .artwork(periods: source.hours.count, columns: Self.columns, courses: courses)
        hasPlaces = courses.contains { !$0.place.isEmpty }
        containsLongText = courses.contains {
            $0.name.count > Self.columns * 5 || $0.place.count > Self.columns * 2 ||
                $0.name.contains("\n") || $0.place.contains("\n")
        }
    }
}

/// The automatic selection follows midnight in the school's time zone.
/// A deliberately chosen week/day stays pinned until "今天" or a term change.
public struct CourseDateSelection: Equatable, Sendable {
    public private(set) var chosenWeek: Int?
    public private(set) var chosenDay: Int?
    public init() {}

    public func week(in term: CampusTerm, now: Date) -> Int {
        min(max(chosenWeek ?? term.week(now), 1), term.length)
    }
    public func day(now: Date) -> Int { chosenDay ?? StudyClock.weekday(now) + 1 }

    /// The toolbar, the selected date and the default day in the editor must
    /// agree. Computing this per page keeps a neighbouring week independent.
    public func displayedDay(in term: CampusTerm, week: Int, fold: Bool, overview: Bool, now: Date) -> Int {
        if overview && term.week(now) == week { return StudyClock.weekday(now) + 1 }
        return min(day(now:now),term.dayCount(week:week,fold:fold,now:now))
    }
    public mutating func browse(week: Int, day: Int? = nil, now: Date) {
        guard (1...32).contains(week), day.map({ (1...7).contains($0) }) ?? true else { return }
        chosenWeek = week
        chosenDay = day ?? self.day(now: now)
    }
}

/// Compact labels for the board and a complete year-aware VoiceOver range.
public struct CourseWeekRange: Sendable {
    public let first, last, spoken: String
    public let changesYear: Bool

    public init(term: CampusTerm, week: Int, now: Date) {
        let monday = term.monday(week)
        let sunday = monday.addingTimeInterval(6 * 86400)
        let calendar = StudyClock.calendar
        let startYear = calendar.component(.year, from: monday)
        let endYear = calendar.component(.year, from: sunday)
        let across = startYear != endYear
        let showFirstYear = across || startYear != calendar.component(.year, from: now)
        func label(_ date: Date, year: Int?, spoken: Bool = false) -> String {
            let month = calendar.component(.month, from: date)
            let day = calendar.component(.day, from: date)
            let prefix = year.map { String($0) + (spoken ? "年" : ".") } ?? ""
            return prefix + (spoken ? "\(month)月\(day)日" : "\(month).\(day)")
        }
        changesYear = across
        first = label(monday, year: showFirstYear ? startYear : nil)
        last = label(sunday, year: across ? endYear : nil)
        spoken = label(monday, year: startYear, spoken: true) + " 至 " + label(sunday, year: endYear, spoken: true)
    }
}

/// The current teaching week is independent of the browsed week. School dates
/// are based on the campus calendar rather than the device's local time zone.
public struct CourseWeekOption: Identifiable, Sendable {
    public let id: Int
    public let monday: String
    public let sunday: String
    public let current: Bool
    public let selected: Bool

    public static func choices(for term: CampusTerm, selected: Int, now: Date) -> [Self] {
        guard (1...32).contains(term.length) else { return [] }
        let current = term.week(now)
        return (1...term.length).map { number in
            let first = term.monday(number)
            return Self(id: number, monday: StudyClock.day(first), sunday: StudyClock.day(first.addingTimeInterval(6 * 86400)),
                        current: number == current, selected: number == selected)
        }
    }

    public var start: String {
        guard let date = StudyClock.date(monday) else { return monday }
        let calendar = StudyClock.calendar
        return "\(calendar.component(.month, from: date)).\(calendar.component(.day, from: date))"
    }
}
