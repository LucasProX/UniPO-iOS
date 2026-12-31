import Foundation

public enum CourseExchange {
    private struct Envelope: Codable {
        let unipoCourseTable: Int
        let term: CampusTerm
    }

    public static func editable(_ original: CampusTerm, details: Bool = false) throws -> Data {
        try original.validate()
        var term = original
        for index in term.courses.indices {
            term.courses[index].lead = -1
            if !details {
                term.courses[index].teacher = ""
                term.courses[index].notes = ""
            }
        }
        let data = try JSONEncoder().encode(Envelope(unipoCourseTable:1,term:term))
        guard data.count <= 512 * 1024 else { throw ToolIssue("课表过大，请先移除长备注") }
        return data
    }

    public static func imported(_ data: Data) throws -> CampusTerm {
        guard data.count <= 512 * 1024, let envelope = try? JSONDecoder().decode(Envelope.self,from:data),
              envelope.unipoCourseTable == 1 else { throw ToolIssue("请使用应用导出的可编辑课表文件") }
        var copy = envelope.term
        try copy.validate()
        copy.id = UUID().uuidString
        for n in copy.courses.indices {
            copy.courses[n].id = UUID().uuidString
            copy.courses[n].lead = -1
            copy.courses[n].weeks.sort()
        }
        return copy
    }

    public static func csv(_ term: CampusTerm, details: Bool = false) throws -> Data {
        try term.validate()
        var result = "\u{FEFF}课程名称,星期,节次,周次,教室,教师,备注\r\n"
        func safe(_ input: String) -> String {
            let first = input.trimmingCharacters(in:.whitespacesAndNewlines).first
            let prefix = first.map { "=+-@".contains($0) } == true ? "'" : ""
            return "\"" + prefix + input.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }
        for course in term.courses.sorted(by:{ ($0.day,$0.first) < ($1.day,$1.first) }) {
            let days = course.weeks.sorted().map(String.init).joined(separator:"、")
            let values = [course.name,"周"+CampusTerm.weekdays[course.day-1],"\(course.first)-\(course.last)节",
                          days,course.place,details ? course.teacher : "", details ? course.notes : ""]
            result += values.map(safe).joined(separator:",") + "\r\n"
        }
        return Data(result.utf8)
    }

    public static func calendar(_ term: CampusTerm, details: Bool = false, alarms: Bool = true) throws -> Data {
        try term.validate()
        let lessons = term.lessons()
        guard !lessons.isEmpty else { throw ToolIssue("这学期还没有课程") }
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0","PRODID:-//UniPO//Student//ZH","CALSCALE:GREGORIAN"]
        for lesson in lessons {
            try Task.checkCancellation()
            let row = lesson.course
            let notes = details ? [row.teacher,row.notes].filter { !$0.isEmpty }.joined(separator:" · ") : nil
            // Recurrences are materialized so odd/even weeks and one-off moves round-trip exactly.
            var id = UUID(uuidString:row.id)?.uuid ?? UUID().uuid
            id.15 ^= UInt8(lesson.week)
            lines.append(ToolDocuments.calendarEvent(id:UUID(uuid:id),title:row.name,location:row.place,
                start:lesson.start,end:lesson.end,notes:notes,lead:alarms ? row.lead : nil))
        }
        return Data((lines+["END:VCALENDAR",""]).joined(separator:"\r\n").utf8)
    }
}

public struct CourseImportLine: Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var label, name, day, periods, weeks, place, teacher, notes, raw: String
    public var include = true

    public init(label:String, name:String, day:String, periods:String, weeks:String, place:String = "",
                teacher:String = "", notes:String = "", raw:String = "") {
        self.label = label; self.name = name; self.day = day
        self.periods = periods; self.weeks = weeks; self.place = place
        self.teacher = teacher; self.notes = notes; self.raw = raw
    }

    public func resolve(in term: CampusTerm,color:Int) throws -> CampusCourse {
        let period = try CourseText.hours(periods)
        let row = CampusCourse(id:id.uuidString,name:name.trimmingCharacters(in:.whitespacesAndNewlines),
            place:place.trimmingCharacters(in:.whitespacesAndNewlines),day:try CourseText.weekday(day),
            first:period.lowerBound,last:period.upperBound,color:color,
            weeks:try CourseText.weeks(weeks,length:term.length),teacher:teacher,notes:notes)
        try row.validate(for:term)
        return row
    }
}

public struct CourseBatch {
    public struct Check: Identifiable {
        public let line: CourseImportLine
        public let error: String?
        public let duplicate: Bool
        public var id: UUID { line.id }
    }
    public let checks: [Check]
    public let result: CampusTerm
    public let added: Int
    public var errors: Int { checks.filter { $0.line.include && $0.error != nil }.count }
    public var canSave: Bool { added > 0 && errors == 0 && result.courses.count <= 200 }

    public init(lines: [CourseImportLine], term: CampusTerm) {
        var pending = term
        var marks = [Check]()
        var colors = Dictionary(term.courses.map { ($0.name,$0.color) }, uniquingKeysWith: { old,_ in old })
        for line in lines {
            var message: String?
            var duplicate = false
            do {
                let row = try line.resolve(in:term, color:colors[line.name] ?? colors.count % 8)
                if line.include {
                    if pending.courses.contains(where:{
                        $0.name == row.name && $0.place == row.place && $0.day == row.day && $0.first == row.first
                            && $0.last == row.last && $0.weeks.sorted() == row.weeks && $0.teacher == row.teacher && $0.notes == row.notes
                    }) { duplicate = true }
                    else if let conflict = pending.courses.first(where:{ !row.commonWeeks($0).isEmpty }) {
                        let first = row.commonWeeks(conflict).first ?? 1
                        message = "第 \(first) 周与「\(conflict.name)」冲突"
                    } else if pending.courses.count >= 200 {
                        message = "每学期最多 200 门课"
                    } else {
                        colors[row.name] = row.color
                        pending.courses.append(row)
                    }
                }
            } catch { message = error.localizedDescription }
            marks.append(Check(line:line,error:message,duplicate:duplicate))
        }
        checks = marks
        added = pending.courses.count - term.courses.count
        result = pending
    }
}
