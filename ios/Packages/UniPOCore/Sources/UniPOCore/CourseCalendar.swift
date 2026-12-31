import Foundation

public enum CourseCalendar {
    private struct Field {
        let key: String
        let parameters: [String]
        let text: String

        init?(_ raw:String) {
            guard let split = raw.firstIndex(of:":") else { return nil }
            let prefix = raw[..<split].split(separator:";")
            guard let first = prefix.first else { return nil }
            key = first.uppercased()
            parameters = prefix.dropFirst().map(String.init)
            text = String(raw[raw.index(after:split)...])
        }

        var decoded: String {
            var slash = false
            var result = ""
            for char in text {
                if slash {
                    result.append(char == "n" || char == "N" ? "\n" : char)
                    slash = false
                } else if char == "\\" { slash = true }
                else { result.append(char) }
            }
            return result
        }
    }

    private static func time(_ value:String, parameters:[String] = [], allowDay:Bool = false) throws -> Date {
        let utc = value.hasSuffix("Z")
        let raw = utc ? String(value.dropLast()) : value
        let short = allowDay && raw.count == 8
        guard short || raw.count == 15 || raw.count == 13 else { throw ToolIssue("请核对日期与时间") }
        var cal = StudyClock.calendar
        if utc { cal.timeZone = TimeZone(secondsFromGMT:0)! }
        else if let field = parameters.first(where:{ $0.uppercased().hasPrefix("TZID=") }) {
            let key = String(field.dropFirst(5)).trimmingCharacters(in:CharacterSet(charactersIn:"\""))
            guard let zone = TimeZone(identifier:key) else { throw ToolIssue("无法识别日历时区") }
            cal.timeZone = zone
        }
        let bytes = Array(raw.utf8)
        guard bytes.count == raw.count, short || bytes[8] == 84 else { throw ToolIssue("时间格式不正确") }
        func int(_ start:Int,_ count:Int) throws -> Int {
            let field = bytes[start..<(start+count)]
            guard field.allSatisfy({ (48...57).contains($0) }) else { throw ToolIssue("请核对日历时间") }
            return field.reduce(0) { $0 * 10 + Int($1) - 48 }
        }
        let parts = try DateComponents(year:int(0,4),month:int(4,2),day:int(6,2),hour:short ? 23 : int(9,2),
                                      minute:short ? 59 : int(11,2),second:short ? 59 : (raw.count == 15 ? int(13,2) : 0))
        guard parts.isValidDate(in:cal), let date = cal.date(from:parts) else { throw ToolIssue("日历日期无效") }
        return date
    }

    private static func dates(from start:Date, rule:String?, term:CampusTerm) throws -> [Date] {
        guard let rule else { return [start] }
        var values = [String:String]()
        for entry in rule.uppercased().split(separator:";") {
            let pair = entry.split(separator:"=",maxSplits:1)
            guard pair.count == 2, ["FREQ","INTERVAL","WKST","BYDAY","UNTIL","COUNT"].contains(String(pair[0])),
                  values[String(pair[0])] == nil else { throw ToolIssue("需要手工核对重复规则") }
            values[String(pair[0])] = String(pair[1])
        }
        guard values["FREQ"] == "WEEKLY", (values["WKST"] ?? "MO") == "MO",
              let step = Int(values["INTERVAL"] ?? "1"), (1...32).contains(step),
              let total = Int(values["COUNT"] ?? "512"), (1...512).contains(total),
              values["COUNT"] != nil || values["UNTIL"] != nil else { throw ToolIssue("仅支持有结束日期或次数的按周循环") }
        let weekday = StudyClock.weekday(start)
        let labels = ["MO","TU","WE","TH","FR","SA","SU"]
        let days = (values["BYDAY"] ?? labels[weekday]).components(separatedBy:",")
        let indexes = Set(days.compactMap { labels.firstIndex(of:$0) }).sorted()
        guard indexes.count == days.count,indexes.contains(weekday) else { throw ToolIssue("请核对日历星期") }
        let end = try values["UNTIL"].map { try time($0,allowDay:true) }
        var result = [Date]()
        for n in 0...32 {
            for day in indexes {
                let date = start.addingTimeInterval(Double(n*step*7+day-weekday)*86400)
                if date < start { continue }
                if result.count >= total || date > (end ?? .distantFuture) { return result }
                guard (1...term.length).contains(term.week(date)) else { throw ToolIssue("循环超出当前学期") }
                result.append(date)
            }
        }
        throw ToolIssue("日历的重复范围过大")
    }

    private static func events(_ data:Data) throws -> [[Field]] {
        guard data.count <= 4*1024*1024, let raw = String(data:data,encoding:.utf8), raw.contains("BEGIN:VCALENDAR")
        else { throw ToolIssue("请选择 UTF-8 格式的日历文件") }
        var result = [[Field]]()
        var current: [Field]?
        var nested = 0
        let text = raw.replacingOccurrences(of:"\r\n",with:"\n")
            .replacingOccurrences(of:"\n ",with:"").replacingOccurrences(of:"\n\t",with:"")
        for raw in text.split(separator:"\n") {
            guard raw.utf8.count <= 32768 else { throw ToolIssue("日历行过长") }
            if raw == "BEGIN:VEVENT" {
                guard current == nil, result.count < 6400 else { throw ToolIssue("日历结构不符合要求或单次日程过多") }
                current = []
                nested = 0
            } else if raw == "END:VEVENT" {
                guard let lines = current, nested == 0 else { throw ToolIssue("日历格式不完整") }
                result.append(lines)
                current = nil
            } else if current != nil {
                if raw.hasPrefix("BEGIN:") { nested += 1 }
                else if raw.hasPrefix("END:") { nested -= 1 }
                else if nested == 0, let field = Field(String(raw)) { current?.append(field) }
                guard nested >= 0, (current?.count ?? 0) <= 128 else { throw ToolIssue("日历内容太复杂，请分学期导入") }
            }
        }
        guard current == nil && !result.isEmpty else { throw ToolIssue("没有找到完整的课程事件") }
        return result
    }

    public static func read(_ data:Data, term:CampusTerm) throws -> [CourseImportLine] {
        try term.validate()
        let cal = StudyClock.calendar
        let times = term.hours
        var rows = [CourseImportLine]()
        var combined = [[String]:Int]()
        for (index,fields) in try events(data).enumerated() {
            try Task.checkCancellation()
            func field(_ name:String) -> Field? { fields.first { $0.key == name } }
            if field("STATUS")?.text == "CANCELLED" { continue }
            let name = field("SUMMARY")?.decoded ?? ""
            let place = field("LOCATION")?.decoded ?? ""
            let notes = field("DESCRIPTION")?.decoded ?? ""
            let label = "日历第 \(index+1) 项"
            let source = ["DTSTART","DTEND","RRULE"].compactMap { field($0)?.text }.joined(separator:"  ")
            do {
                guard field("RECURRENCE-ID") == nil, field("RDATE") == nil,
                      let a = field("DTSTART"), let b = field("DTEND") else { throw ToolIssue("请核对单次调课和起止时间") }
                let start = try time(a.text,parameters:a.parameters)
                let end = try time(b.text,parameters:b.parameters)
                func minute(_ at:Date) -> Int { cal.component(.hour,from:at) * 60 + cal.component(.minute,from:at) }
                guard cal.isDate(start,inSameDayAs:end),cal.component(.second,from:start) == 0,cal.component(.second,from:end) == 0,
                      let first = times.firstIndex(where:{ CampusPeriod.minute($0.start) == minute(start) }),
                      let last = times.firstIndex(where:{ CampusPeriod.minute($0.end) == minute(end) }),
                      last >= first else { throw ToolIssue("实际时间与当前节次不符") }
                var excluded = Set<String>()
                for ex in fields where ex.key == "EXDATE" {
                    for part in ex.text.components(separatedBy:",") {
                        excluded.insert(StudyClock.day(try time(part,parameters:ex.parameters,allowDay:true)))
                    }
                }
                let days = try dates(from:start,rule:field("RRULE")?.text,term:term)
                guard !days.isEmpty, days.allSatisfy({ (1...term.length).contains(term.week($0)) })
                else { throw ToolIssue("日期超出当前学期") }
                for stamp in days where !excluded.contains(StudyClock.day(stamp)) {
                    let week = term.week(stamp)
                    let day = String(StudyClock.weekday(stamp)+1)
                    let hours = "\(first+1)-\(last+1)"
                    let key = [name,day,hours,place,notes]
                    if let prior = combined[key] {
                        let initial = try CourseText.weeks(rows[prior].weeks,length:term.length)
                        rows[prior].weeks = Set(initial+[week]).sorted().map(String.init).joined(separator:"、")
                    } else {
                        combined[key] = rows.count
                        rows.append(.init(label:label,name:name,day:day,periods:hours,weeks:String(week),place:place,notes:notes,raw:source))
                    }
                }
            } catch {
                rows.append(.init(label:label,name:name,day:"",periods:"",weeks:"",place:place,notes:notes,
                                  raw:error.localizedDescription + "\n" + source))
            }
            guard rows.count <= 400 else { throw ToolIssue("请将日历按学期拆分后再试") }
        }
        guard !rows.isEmpty else { throw ToolIssue("没有可用的课程日程") }
        return rows
    }
}
