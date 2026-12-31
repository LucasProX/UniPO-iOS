import Foundation

public enum CourseText {
    public static let sample = "课程名称,星期,节次,周次,教室,教师,备注\n高等数学,一,1-2,1-16,南教302,陈老师,\n程序设计,周三,5-6,1-15单,机房2,,上机"
    private static let numbers = ["零","一","二","三","四","五","六","七","八","九","十","十一","十二","十三","十四","十五","十六"]

    private static func standard(_ value:String) -> String {
        String(value.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
            .map { "‐‑‒–—−~～至到".contains($0) ? Character("-") : $0 })
    }

    private static func strip(_ value:String,_ tokens:[String]) -> String {
        tokens.reduce(value) { $0.replacingOccurrences(of:$1,with:"") }
    }

    public static func weekday(_ value:String) throws -> Int {
        let text = strip(standard(value),["星期","周","礼拜"])
        let n = Int(text) ?? (text == "天" ? 7 : (CampusTerm.weekdays.firstIndex(of:text) ?? -1) + 1)
        guard (1...7).contains(n) else { throw ToolIssue("请核对星期") }
        return n
    }

    private static func range(_ value:String, limit:Int, message:String) throws -> ClosedRange<Int> {
        func number(_ value:Substring) -> Int? { Int(value) ?? numbers.firstIndex(of:String(value)) }
        let fields = value.split(separator:"-",omittingEmptySubsequences:false)
        guard fields.count <= 2, let a = fields.first.flatMap(number), let b = fields.last.flatMap(number),
              a >= 1, a <= b, b <= limit else { throw ToolIssue(message) }
        return a...b
    }

    public static func hours(_ value:String) throws -> ClosedRange<Int> {
        let text = strip(standard(value),["第","节","[","]"]).replacingOccurrences(of:"、",with:",")
        var result = [Int]()
        guard text.count <= 100 else { throw ToolIssue("节次过长") }
        for field in text.components(separatedBy:",") {
            result.append(contentsOf:try range(field,limit:16,message:"请核对上课节次"))
        }
        guard let a = result.first, let b = result.last, b >= a, result == Array(a...b) else {
            throw ToolIssue("同一行只能导入连续节次")
        }
        return a...b
    }

    public static func weeks(_ value:String, length:Int) throws -> [Int] {
        guard (1...32).contains(length), value.utf16.count <= 300 else { throw ToolIssue("请核对学期周数") }
        let cleaned = strip(standard(value),["第","星期","周","(",")","[","]"])
        let text = cleaned.replacingOccurrences(of:"單",with:"单").replacingOccurrences(of:"雙",with:"双")
            .replacingOccurrences(of:"、",with:",").replacingOccurrences(of:";",with:",")
        if ["每","全","全部"].contains(text) { return Array(1...length) }
        func parity(_ c:Character) -> Bool { c == "单" || c == "双" }
        let common = text.filter(parity).count == 1 && text.last.map(parity) == true ? text.last : nil
        var result = Set<Int>()
        for part in text.components(separatedBy:",") {
            guard !part.isEmpty, part.filter(parity).count <= 1 else { throw ToolIssue("请核对单双周") }
            let flag = part.first(where:parity) ?? common
            let number = strip(part,["单","双"])
            let set = try range(number.isEmpty && flag != nil ? "1-\(length)" : number, limit:length,message:"周次应在 1 到 \(length) 之间")
            let selected = set.filter { flag == nil || ($0.isMultiple(of:2) == (flag == "双")) }
            guard !selected.isEmpty else { throw ToolIssue("周次与单双周不符") }
            result.formUnion(selected)
        }
        return result.sorted()
    }

    /// Delimiter detection ignores quoted fields. CRLF, quoted line breaks and doubled quotes are retained.
    public static func cells(_ input: String) throws -> [[String]] {
        guard input.utf8.count <= 4 * 1024 * 1024 else { throw ToolIssue("课表文件不能超过 4 MB") }
        let raw = input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:"\u{FEFF}",with:"")
        let firstLine = raw.prefix { $0 != "\n" }
        let delimiter: Character = firstLine.contains("\t") ? "\t" : firstLine.contains(",") ? "," : firstLine.contains("，") ? "，" : ","
        var rows = [[String]]()
        var row = [String]()
        var cell = ""
        var quoted = false
        var closed = false
        var index = raw.startIndex
        var count = 0
        func finishCell() throws {
            guard row.count < 128, cell.utf8.count <= 16384 else { throw ToolIssue("表格列数过多或有超长单元格") }
            row.append(cell.trimmingCharacters(in:.whitespacesAndNewlines))
            cell = ""
            closed = false
            count += 1
            guard count <= 40000 else { throw ToolIssue("单元格过多，请仅导入课表区域") }
        }
        func finishRow() throws {
            try finishCell()
            if row.contains(where:{ !$0.isEmpty }) { rows.append(row) }
            row = []
            guard rows.count <= 2000 else { throw ToolIssue("表格超过 2000 行") }
        }
        while index < raw.endIndex {
            let char = raw[index]
            index = raw.index(after:index)
            if quoted {
                if char == "\"" {
                    if index < raw.endIndex && raw[index] == "\"" {
                        cell.append("\"")
                        index = raw.index(after:index)
                    } else {
                        quoted = false
                        closed = true
                    }
                } else { cell.append(char) }
            } else if char == delimiter {
                try finishCell()
            } else if char == "\n" {
                try finishRow()
            } else if char == "\"" && cell.isEmpty && !closed {
                quoted = true
            } else if closed && !char.isWhitespace {
                throw ToolIssue("引号后存在多余内容，请检查表格格式")
            } else { cell.append(char) }
        }
        guard !quoted else { throw ToolIssue("表格存在未闭合的引号") }
        if !cell.isEmpty || !row.isEmpty { try finishRow() }
        return rows
    }

    private static let aliases = [
        ["课程","课程名称","课程名","科目","科目名称","教学课程","课程信息","课程中文名","名称"],
        ["星期","上课星期","星期几","周几","星期数"],
        ["节次","上课节次","上课时间","上课节数","时间","课节"],
        ["周","周次","周数","上课周","上课周次","教学周","周次范围"],
        ["教室","上课教室","地点","上课地点","教室名称","场地"],
        ["教师","老师","任课教师","教师姓名","授课教师","任课老师"],
        ["备注","说明"]
    ]

    public static func parse(_ text:String) throws -> [CourseImportLine] {
        try parse(rows:cells(text))
    }

    public static func parse(rows:[[String]],merged:[String:Int] = [:]) throws -> [CourseImportLine] {
        guard !rows.isEmpty, rows.count <= 2000 else { throw ToolIssue("未读取到可识别的课表区域") }
        var result = [CourseImportLine]()
        for (i, header) in rows.prefix(20).enumerated() {
            let fields = header.map { standard($0) }
            let map = aliases.map { aliases in fields.firstIndex { aliases.contains($0) } }
            if map.prefix(4).allSatisfy({ $0 != nil }) {
                for (index,row) in rows.enumerated().dropFirst(i+1) {
                    func field(_ n:Int) -> String {
                        guard let at = map[n], row.indices.contains(at) else { return "" }
                        let out = row[at]
                        if out.hasPrefix("'"), let first = out.dropFirst().trimmingCharacters(in:.whitespaces).first,
                           "=+-@".contains(first) { return String(out.dropFirst()) }
                        return out
                    }
                    if (0...3).allSatisfy({ field($0).isEmpty }) { continue }
                    result.append(.init(label:"第 \(index+1) 行",name:field(0),day:field(1),periods:field(2),weeks:field(3),
                                        place:field(4),teacher:field(5),notes:field(6),raw:row.joined(separator:"  ")))
                }
                break
            }
            let days = fields.enumerated().compactMap { n,text -> (Int,Int)? in
                guard let value = try? weekday(text), Int(text) == nil else { return nil }
                return (n,value)
            }
            if days.count >= 3 {
                for (index,row) in rows.enumerated().dropFirst(i+1) {
                    let period = row.prefix(days.first?.0 ?? 1).first { (try? hours($0)) != nil } ?? ""
                    for (column,day) in days where row.indices.contains(column) && !row[column].isEmpty {
                        var label = period
                        if let last = merged["\(index):\(column)"], rows.indices.contains(last),
                           let a = try? hours(period), let other = rows[last].prefix(column).first(where:{ (try? hours($0)) != nil }),
                           let b = try? hours(other) { label = "\(a.lowerBound)-\(b.upperBound)" }
                        result.append(gridEntry(row[column],label:"第 \(index+1) 行 · 周\(CampusTerm.weekdays[day-1])",day:day,periods:label))
                    }
                }
                break
            }
        }
        if result.isEmpty {
            for (index,row) in rows.enumerated() where !row.isEmpty {
                let fields = row.count == 1 ? row[0].split(whereSeparator:\.isWhitespace).map(String.init) : row
                func field(_ n:Int) -> String { fields.indices.contains(n) ? fields[n] : "" }
                if aliases[0].contains(field(0)) { continue }
                result.append(.init(label:"第 \(index+1) 行",name:field(0),day:field(1),periods:field(2),weeks:field(3),
                                    place:field(4),teacher:field(5),notes:field(6),raw:row.joined(separator:"  ")))
            }
        }
        guard (1...400).contains(result.count) else { throw ToolIssue("请选择包含 1 到 400 条课程的区域") }
        return result
    }

    public static func gridEntry(_ value:String,label:String,day:Int,periods:String) -> CourseImportLine {
        var parts = value.split(whereSeparator:{ $0.isNewline || $0 == "|" || $0 == ";" || $0 == "；" }).map {
            $0.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        if parts.count < 2 { parts = value.split(whereSeparator:\.isWhitespace).map(String.init) }
        var name = parts.first ?? ""
        if !parts.isEmpty { parts.removeFirst() }
        var weeks = ""
        var slot = periods
        var teacher = ""
        if let field = parts.firstIndex(where:{ $0.contains("周") && $0.contains(where:\.isNumber) }) {
            weeks = parts.remove(at:field)
        }
        if let field = parts.firstIndex(where:{ $0.contains("节") && (try? hours($0)) != nil }) {
            slot = parts.remove(at:field)
        }
        if let field = parts.firstIndex(where:{ $0.hasSuffix("老师") || $0.hasSuffix("教授") }) {
            teacher = parts.remove(at:field)
        }
        if name.utf16.count > 60 { name = "" }
        return .init(label:label,name:name,day:String(day),periods:slot,weeks:weeks,
                     place:parts.joined(separator:" "),teacher:teacher,raw:value)
    }
}
