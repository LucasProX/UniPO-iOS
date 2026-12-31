import Foundation

public struct CourseFocus: Sendable {
    public enum Phase: String, Sendable { case teaching, pause, soon, today, later }
    public let lesson: CampusLesson
    public let phase: Phase
    public let label: String
    public var active: Bool { phase == .teaching || phase == .pause }
    /// The next change of state, using the timetable's own period boundaries.
    public let nextBell: Date
    private var bellTime: String {
        let calendar = StudyClock.calendar
        return CampusPeriod.clock(calendar.component(.hour, from: nextBell) * 60 + calendar.component(.minute, from: nextBell))
    }
    public var clock: String { active ? "至 " + bellTime : bellTime }
    public var clockNote: String {
        switch phase {
        case .teaching: return bellTime + " 下课"
        case .pause: return bellTime + " 继续"
        default: return lesson.clock
        }
    }
}

public extension CampusTerm {
    func dayCount(week target:Int, fold:Bool, now:Date = Date()) -> Int {
        guard fold, !(week(now) == target && StudyClock.weekday(now) > 4) else { return 7 }
        return courses.contains(where: { $0.day > 5 && $0.weeks.contains(target) }) ? 7 : 5
    }

    func currentRow(_ now:Date) -> Double? {
        let calendar = StudyClock.calendar
        let minute = calendar.component(.hour,from:now) * 60 + calendar.component(.minute,from:now)
        guard let start = hours.first.flatMap({ CampusPeriod.minute($0.start) }), start <= minute else { return nil }
        for (index,hour) in hours.enumerated() {
            guard let low = CampusPeriod.minute(hour.start), let high = CampusPeriod.minute(hour.end),
                  high > low else { continue }
            if minute < high {
                return Double(index) + max(0,Double(minute - low) / Double(high - low))
            }
        }
        return nil
    }

    /// Expand only the next occurrence per course. Do not sort thousands of rows for a one-minute clock.
    func nextFocus(_ now:Date = Date()) -> CourseFocus? {
        let current = week(now)
        let weekday = StudyClock.weekday(now) + 1
        let calendar = StudyClock.calendar
        let minute = calendar.component(.hour,from:now) * 60 + calendar.component(.minute,from:now)
        var candidate: CampusLesson?
        let anchor = monday(1)
        for course in courses {
            guard course.first >= 1, course.last >= course.first, course.last <= hours.count,
                  let start = CampusPeriod.minute(hours[course.first-1].start),
                  let end = CampusPeriod.minute(hours[course.last-1].end) else { continue }
            let past = course.day < weekday || (course.day == weekday && minute >= end)
            guard let next = course.weeks.filter({ $0 >= current + (past ? 1 : 0) }).min() else { continue }
            let day = Double(next - 1) * 7 + Double(course.day - 1)
            let base = anchor.addingTimeInterval(day * 86400)
            let at = base.addingTimeInterval(Double(start) * 60)
            if let candidate, candidate.start <= at { continue }
            candidate = CampusLesson(week:next,course:course,start:at,end:base.addingTimeInterval(Double(end) * 60))
        }
        guard let lesson = candidate else { return nil }
        let start = lesson.start
        if start <= now {
            for row in hours[(lesson.course.first - 1)..<lesson.course.last] {
                guard let from = CampusPeriod.minute(row.start), let to = CampusPeriod.minute(row.end),
                      to > minute else { continue }
                let pause = minute < from
                let bell = calendar.startOfDay(for: start).addingTimeInterval(Double(pause ? from : to) * 60)
                return CourseFocus(lesson: lesson, phase: pause ? .pause : .teaching,
                                   label: pause ? "课间休息" : "上课中", nextBell: bell)
            }
            return nil
        }
        if !calendar.isDate(start,inSameDayAs:now) {
            let day = calendar.dateComponents([.month,.day],from:start)
            let nextDay = calendar.isDate(start,inSameDayAs:now.addingTimeInterval(86400))
            let label = nextDay ? "明天" : "\(day.month ?? 1).\(day.day ?? 1) 周" + Self.weekdays[StudyClock.weekday(start)]
            return CourseFocus(lesson:lesson,phase:.later,label:label,nextBell:start)
        }
        let minutes = Int(ceil(start.timeIntervalSince(now) / 60))
        return CourseFocus(lesson:lesson,phase:minutes <= 60 ? .soon : .today,
                           label:minutes <= 60 ? "\(minutes) 分钟后" : "下节课", nextBell:start)
    }
}

public enum CourseLook: String, CaseIterable, Codable, Sendable {
    case sky = "晴空", lake = "青岚", ink = "水墨"
}

// These choices contain no course, room or identity information beyond the local partition key.
public struct CoursePreferences {
    private let key: String
    private let defaults: UserDefaults
    public init(base:URL, owner:Int64?, defaults:UserDefaults = .standard) {
        key = "course.ui." + Data(base.absoluteString.utf8).base64EncodedString() + "." + (owner.map(String.init) ?? "guest")
        self.defaults = defaults
    }
    public var showOnLaunch:Bool {
        get { defaults.bool(forKey:key+".launch") }
        nonmutating set { defaults.set(newValue,forKey:key+".launch") }
    }
    public var fold:Bool {
        get { defaults.bool(forKey:key+".fold") }
        nonmutating set { defaults.set(newValue,forKey:key+".fold") }
    }
    public var look:CourseLook {
        get { CourseLook(rawValue:defaults.string(forKey:key+".look") ?? "") ?? .sky }
        nonmutating set { defaults.set(newValue.rawValue,forKey:key+".look") }
    }
    public func reset() {
        for suffix in [".look",".fold",".launch"] { defaults.removeObject(forKey:key+suffix) }
    }
}

@MainActor public final class CourseShortcut {
    public static let shared = CourseShortcut()
    public static let action = "com.unipo.timetable"
    public static let notification = Notification.Name("UniPO.openTimetable")
    public private(set) var requested = false
    @discardableResult public func receive(_ type:String) -> Bool {
        guard type == Self.action else { return false }
        requested = true
        NotificationCenter.default.post(name:Self.notification,object:nil)
        return true
    }
    public func consume() { requested = false }
}
