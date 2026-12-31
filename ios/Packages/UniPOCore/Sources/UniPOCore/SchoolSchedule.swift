import Foundation

public struct CampusPeriod: Codable, Equatable, Sendable {
    public var start, end: String

    public init(start: String, end: String) { self.start = start; self.end = end }

    public static let standard = [480,535,600,655,840,895,960,1015,1110,1165,1220,1275].map {
        Self(start: Self.clock($0), end: Self.clock($0+45))
    }
    public static func minute(_ text: String) -> Int? {
        let values = text.split(separator:":", omittingEmptySubsequences:false)
        guard values.count == 2, (1...2).contains(values[0].count), values[1].count == 2,
              text.utf8.allSatisfy({ $0 == 58 || (48...57).contains($0) }),
              let hour = Int(values[0]), let minute = Int(values[1]), (0..<24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }

    public static func clock(_ minute: Int) -> String {
        String(format:"%02d:%02d", minute / 60, minute % 60)
    }
}

public struct CampusCourse: Codable, Equatable, Identifiable, Sendable {
    public var id, name, place: String
    public var day, first, last, color: Int
    public var weeks: [Int]
    public var teacher, notes: String
    public var lead: Int

    public init(id: String = UUID().uuidString, name: String = "", place: String = "", day: Int = 1,
                first: Int = 1, last: Int = 2, color: Int = 0, weeks: [Int] = Array(1...16),
                teacher: String = "", notes: String = "", lead: Int = -1) {
        self.id = id
        self.name = name
        self.place = place
        self.day = day
        self.first = first
        self.last = last
        self.color = color
        self.weeks = weeks
        self.teacher = teacher
        self.notes = notes
        self.lead = lead
    }

    public func commonWeeks(_ other: CampusCourse) -> [Int] {
        guard day == other.day && last >= other.first && first <= other.last else { return [] }
        return Set(weeks).intersection(other.weeks).sorted()
    }

    public var weekLabel: String {
        let sorted = Set(weeks).sorted()
        guard let first = sorted.first else { return "未选周次" }
        let alternating = sorted.count > 1 && zip(sorted, sorted.dropFirst()).allSatisfy { $1 == $0 + 2 }
        let delta = alternating ? 2 : 1
        var begin = first
        var previous = first
        var fields = [String]()
        for week in sorted.dropFirst() {
            if week != previous + delta {
                fields.append(previous == begin ? "\(begin)" : "\(begin)-\(previous)")
                begin = week
            }
            previous = week
        }
        fields.append(previous == begin ? "\(begin)" : "\(begin)-\(previous)")
        return fields.joined(separator:"、") + " 周" + (alternating ? (first.isMultiple(of:2) ? "（双周）" : "（单周）") : "")
    }

    public func validate(for term: CampusTerm) throws {
        guard !id.isEmpty, id.utf8.count <= 80,
              !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              name.utf16.count <= 60, place.utf16.count <= 80, teacher.utf16.count <= 40, notes.utf16.count <= 300
        else { throw ToolIssue("课程名称、地点或备注长度不合适") }
        guard (1...7).contains(day), first >= 1, first <= last, last <= term.hours.count
        else { throw ToolIssue("请检查「\(name)」的星期与节次") }
        guard !weeks.isEmpty, weeks.count <= term.length, weeks.allSatisfy({ $0 >= 1 && $0 <= term.length }),
              Set(weeks).count == weeks.count else { throw ToolIssue("请检查「\(name)」的周次，不能重复或超出学期") }
        guard (0...7).contains(color), (-1...1440).contains(lead) else { throw ToolIssue("检查颜色和课前提醒") }
    }
}

public struct CampusLesson: Identifiable, Sendable {
    public let week: Int
    public let course: CampusCourse
    public let start, end: Date
    public var id: String { "\(course.id)-\(week)" }
    public var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    public var clock: String {
        let cal = StudyClock.calendar
        let show: (Date) -> String = { CampusPeriod.clock(cal.component(.hour,from:$0)*60 + cal.component(.minute,from:$0)) }
        return show(start) + "–" + show(end)
    }
}

public struct CampusTerm: Codable, Equatable, Identifiable, Sendable {
    public var id, name, start: String
    public var length: Int
    public var hours: [CampusPeriod]
    public var courses: [CampusCourse]

    public init(id: String = UUID().uuidString, name: String, start: String, length: Int = 20,
                hours: [CampusPeriod] = CampusPeriod.standard, courses: [CampusCourse] = []) {
        self.id = id
        self.name = name
        self.start = start
        self.length = length
        self.hours = hours
        self.courses = courses
    }

    public static func monday(of date: Date) -> Date {
        StudyClock.calendar.startOfDay(for:date).addingTimeInterval(-Double(StudyClock.weekday(date)) * 86400)
    }

    public static func blank(now: Date = Date()) -> CampusTerm {
        let calendar = StudyClock.calendar
        let month = calendar.component(.month,from:now)
        let year = calendar.component(.year,from:now) - (month == 1 ? 1 : 0)
        let fall = month == 1 || month >= 8
        let day = calendar.date(from:DateComponents(year:year,month:fall ? 9 : 2,day:fall ? 1 : 23)) ?? now
        return CampusTerm(name:"\(year) " + (fall ? "秋季学期" : "春季学期"), start:StudyClock.day(monday(of:day)))
    }

    public func week(_ day: Date = Date()) -> Int {
        guard let first = StudyClock.date(start) else { return 1 }
        return ToolDates.days(from:first,to:Self.monday(of:day),calendar:StudyClock.calendar) / 7 + 1
    }

    public func outsideTermLabel(_ day: Date = Date()) -> String? {
        let index = week(day)
        if index < 1 { return "尚未开学" }
        if index > length { return "学期已结束" }
        return nil
    }

    public func monday(_ week: Int) -> Date {
        (StudyClock.date(start) ?? Date()).addingTimeInterval((Double(week) - 1) * 604800)
    }

    public func lessons(week: Int? = nil) -> [CampusLesson] {
        guard let first = StudyClock.date(start) else { return [] }
        var result = [CampusLesson]()
        for course in courses {
            guard course.first > 0 && course.last >= course.first && course.last <= hours.count,
                  let from = CampusPeriod.minute(hours[course.first-1].start),
                  let to = CampusPeriod.minute(hours[course.last-1].end) else { continue }
            for index in course.weeks where week == nil || week == index {
                let offset = (Double(index)-1)*7 + Double(course.day)-1
                let date = first.addingTimeInterval(offset * 86400)
                result.append(CampusLesson(week:index,course:course,start:date.addingTimeInterval(Double(from)*60),
                                          end:date.addingTimeInterval(Double(to)*60)))
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    /// An unfinished editor can have a blank name. Project only the selected
    /// weeks and periods so reminder choices don't depend on input order.
    public func occurrences(of course: CampusCourse) -> [CampusLesson] {
        guard (1...7).contains(course.day), !course.weeks.isEmpty,
              course.weeks.allSatisfy({ $0 > 0 && $0 <= length }) else { return [] }
        var local = self
        local.courses = [course]
        return local.lessons()
    }

    public func reminderAvailable(for course:CampusCourse,now:Date = Date()) -> Bool {
        if course.lead < 0 { return course.lead == -1 }
        guard let last = occurrences(of:course).last else { return false }
        return AgendaTiming.valid(at:last.start,lead:course.lead,now:now)
    }

    public func scheduleOverlap(_ course:CampusCourse,local:[StudyBlock]) -> String? {
        for slot in occurrences(of:course) {
            guard let event = local.first(where:{ $0.start < slot.end && $0.end > slot.start }) else { continue }
            return "第 \(slot.week) 周 \(StudyClock.day(slot.start)) \(slot.clock) 与「\(event.title)」重叠，可以同时保留。"
        }
        return nil
    }

    public func validate() throws {
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, name.utf16.count <= 40,
              !id.isEmpty, id.utf8.count <= 80 else { throw ToolIssue("请填写学期名称，最多 40 字") }
        guard let first = StudyClock.date(start), StudyClock.weekday(first) == 0, (1...32).contains(length)
        else { throw ToolIssue("学期从周一开始，共 1 到 32 周") }
        guard (1...16).contains(hours.count) else { throw ToolIssue("每天可设 1 到 16 节课") }
        var previous = 0
        for (i, range) in hours.enumerated() {
            guard let low = CampusPeriod.minute(range.start), let high = CampusPeriod.minute(range.end),
                  previous <= low, high > low else { throw ToolIssue("第 \(i + 1) 节时间不正确或与上一节重叠") }
            previous = high
        }
        guard courses.count <= 200, Set(courses.map(\.id)).count == courses.count else {
            throw ToolIssue("课程超过 200 门或有重复编号")
        }
        // At most 32 validated teaching weeks. Avoid allocating a set for each pair.
        var weeks = [UInt32]()
        weeks.reserveCapacity(courses.count)
        for (index, row) in courses.enumerated() {
            try row.validate(for:self)
            let mask = row.weeks.reduce(UInt32(0)) { $0 | (UInt32(1) << ($1 - 1)) }
            weeks.append(mask)
            for offset in 0..<index {
                let other = courses[offset]
                if row.day != other.day || row.last < other.first || other.last < row.first { continue }
                let common = mask & weeks[offset]
                if common != 0 {
                    let week = common.trailingZeroBitCount + 1
                    throw ToolIssue("「\(row.name)」与「\(other.name)」在第 \(week) 周周\(Self.weekdays[row.day-1])第 \(max(row.first,other.first)) 节冲突")
                }
            }
        }
    }

    public static let weekdays = ["一","二","三","四","五","六","日"]

    public func editing(_ id: String?, onlyWeek: Int? = nil, replacement: CampusCourse?) throws -> CampusTerm {
        var output = self
        if let id {
            guard let index = courses.firstIndex(where:{ $0.id == id }) else { throw ToolIssue("课程已更新，请返回重试") }
            if let onlyWeek {
                guard courses[index].weeks.contains(onlyWeek) else { throw ToolIssue("本周没有这节课") }
                output.courses[index].weeks.removeAll { $0 == onlyWeek }
                if output.courses[index].weeks.isEmpty { output.courses.remove(at:index) }
            } else { output.courses.remove(at:index) }
        }
        if var new = replacement {
            if onlyWeek != nil {
                guard new.weeks.count == 1 else { throw ToolIssue("单次调课只能改到一个周次") }
                new.id = UUID().uuidString
            }
            new.weeks.sort()
            output.courses.append(new)
        }
        try output.validate()
        return output
    }
}

public struct CampusSchedule: Codable, Equatable, Sendable {
    public private(set) var terms: [CampusTerm]
    public private(set) var active: String

    public init(_ first:CampusTerm = .blank()) {
        terms = [first]
        active = first.id
    }

    public var current: CampusTerm { terms.first { $0.id == active } ?? terms.first ?? .blank() }

    public mutating func select(_ id: String) throws {
        guard terms.contains(where:{ $0.id == id }) else { throw ToolIssue("没有找到对应学期") }
        active = id
    }

    public mutating func save(_ term: CampusTerm) throws {
        try term.validate()
        if let at = terms.firstIndex(where:{ $0.id == term.id }) { terms[at] = term }
        else {
            guard terms.count < 32 else { throw ToolIssue("最多保留 32 个学期，请先导出并清理旧学期") }
            terms.append(term)
            active = term.id
        }
    }

    public mutating func remove(_ id: String) throws {
        guard terms.count > 1 else { throw ToolIssue("请先新建另一个学期") }
        terms.removeAll { $0.id == id }
        if active == id { active = terms[0].id }
    }

    public func validate() throws {
        guard terms.count <= 32, terms.contains(where:{ $0.id == active }),
              Set(terms.map(\.id)).count == terms.count else { throw ToolIssue("学期目录不完整，请先检查备份") }
        try terms.forEach { try $0.validate() }
    }
}
