import Foundation

/// One-based weekday numbers line up with CampusCourse.day. A window never
/// crosses the term's week boundary, even when weekends have been folded.
public struct CourseWindow: Equatable, Sendable {
    public let first: Int
    public let count: Int
    public var days: Range<Int> { first..<(first+count) }

    /// Keep the real-time reminder on today's page. On other dates the
    /// lesson must belong to the visible range, including its week.
    public func shows(_ focus: CourseFocus, term: CampusTerm, week: Int, selected: Int,
                      wholeWeek: Bool, now: Date) -> Bool {
        let current = term.week(now)
        guard week == min(max(current, 1), term.length) else { return false }
        if wholeWeek || (week == current && selected == StudyClock.weekday(now) + 1) { return true }
        return focus.lesson.week == week && days.contains(focus.lesson.course.day)
    }

    public func dayTitle(_ number: Int, term: CampusTerm, week: Int, now: Date) -> String {
        guard days.contains(number) else { return "" }
        let calendar = StudyClock.calendar
        let monday = term.monday(week)
        let date = monday.addingTimeInterval(Double(number-1) * 86400)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let year = calendar.component(.year, from: date)
        let weekday = "周" + CampusTerm.weekdays[number-1]
        if count == 1 {
            let prefix = year == calendar.component(.year, from: now) ? "" : "\(year)年"
            return "\(prefix)\(month)月\(day)日 \(weekday)"
        }
        let sunday = monday.addingTimeInterval(6 * 86400)
        if calendar.component(.month, from: monday) != calendar.component(.month, from: sunday) {
            return "\(month)/\(day) \(weekday)"
        }
        return weekday
    }

    public init(days: Int, selected: Int, width: Double, letter: Double, wholeWeek: Bool = false) {
        let total = min(max(days,1),7)
        // Reserve room for six full-width characters after the time rail and cell padding.
        // This lets common names like 中国近现代史 stay on a single line before their suffix.
        let fit = ((width - 61) / (max(1,letter) * 6 + 19)).rounded(.down)
        let size = wholeWeek ? total : Int(min(max(1,fit),Double(total)))
        count = size
        first = min(max(1,selected - (size - 1)/2),total - size + 1)
    }

    /// Grid layout uses fractional points. Dividing an exact three-character width
    /// back by the single-letter width may yield 2.9999999999999996.
    public static func columns(width: Double, letter: Double) -> Int {
        guard width.isFinite, letter.isFinite, width > 0, letter > 0 else { return 1 }
        return Int(min(60, max(1, (width / letter + 0.000_001).rounded(.down))))
    }

    /// Balance complete titles without truncating the user's real course name,
    /// touching mixed-script text or destroying explicit line breaks.
    public static func heading(_ text: String, columns: Int, maxLines: Int = 2) -> String {
        let length = text.count
        guard maxLines >= 2, columns >= 3, length > columns,
              text.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }) else { return text }
        let lines = 1 + (length - 1) / columns
        guard lines <= maxLines else { return text }
        if lines > 2 {
            // A four-character unit is easier to scan intact than a stray two-character
            // ending. Only rebalance when the other two lines still fit at the same size.
            if lines == 3, columns >= 4, length >= 10, length - 4 <= 2 * columns,
               ["实践基础", "理论基础", "设计基础", "课程设计", "综合实验", "综合实训",
                "教学实践", "设计实践", "研究方法", "案例分析"].contains(String(text.suffix(4))) {
                let subject = text.dropLast(4)
                let split = (subject.count + 1) / 2
                return [String(subject.prefix(split)), String(subject.dropFirst(split)), String(text.suffix(4))]
                    .joined(separator: "\n")
            }
            guard length % columns == 1 else { return text }
            if lines == 3, text.hasPrefix("中国") {
                return "中国\n" + heading(String(text.dropFirst(2)), columns: columns)
            }
            var result = [String(text.prefix(columns - 1))]
            var middle = text.dropFirst(columns - 1).dropLast(2)
            while !middle.isEmpty {
                result.append(String(middle.prefix(columns)))
                middle = middle.dropFirst(columns)
            }
            result.append(String(text.suffix(2)))
            return result.joined(separator: "\n")
        }
        if maxLines >= 3, (4...5).contains(columns), text.hasPrefix("中国"), text.hasSuffix("纲要"),
           (3...columns).contains(length-4) {
            return String(text.prefix(2)) + "\n" + String(text.dropFirst(2).dropLast(2)) + "\n纲要"
        }
        let split: Int
        let suffixes = ["导论","原理","实验","实训","设计","基础","概论","实践","方法","专题","教程","理论","实习","概览","纲要"]
        if text.hasSuffix("纲要"), length >= 6, length-2 <= columns { split = length-2 }
        else if text.hasPrefix("中国"), length-2 <= columns { split = 2 }
        else if length >= 6, length-2 <= columns, suffixes.contains(where:{ text.hasSuffix($0) }) { split = length-2 }
        else if length >= 7, columns >= 4, length-4 <= columns { split = 4 }
        else { split = length / 2 }
        return String(text.prefix(split)) + "\n" + String(text.dropFirst(split))
    }
}

extension CampusTerm {
    /// The grid represents an exact date. The toolbar is also used to build
    /// a recurring timetable at the start of term.
    public func initialWeeks(at week: Int, fromCell: Bool = false) -> [Int] {
        let last = max(1, length)
        let selected = min(max(1, week), last)
        return fromCell || selected > 16 ? [selected] : Array(1...min(16, last))
    }
}

/// The full-week overview still needs three complete Chinese characters per
/// line on a 320-point phone. The width is measured after the two gutters.
public struct CourseOverviewCell: Sendable {
    public let inset: Double
    public let letter: Double
    public let columns: Int

    public init(width: Double) {
        inset = width < 39 ? 1.25 : 2
        let usable = width - 2 * inset - 1
        letter = min(13, max(11, usable / 3))
        columns = CourseWindow.columns(width:usable, letter:letter)
    }
}

/// Heights for a wide timetable. One long single-period class should only expand its own row.
/// Keep the same offsets for the time rail, empty slots, course blocks and current time marker.
public struct CourseRowPlan: Sendable {
    public let heights: [Double]
    private let offsets: [Double]
    public var total: Double { offsets.last ?? 0 }

    public init(periods: Int, base: Double, letter: Double, width: Double,
                window: CourseWindow?, courses: [CampusCourse]) {
        let size = max(1, letter)
        var rows = Array(repeating: max(1, base), count: min(max(periods, 0), 16))
        if let window {
            let available = (width - 59) / Double(window.count) - 18
            let columns = CourseWindow.columns(width: available, letter: size)
            for course in courses where course.first == course.last && window.days.contains(course.day) &&
                course.first >= 1 && course.first <= rows.count {
                let lines = Self.lines(for: course.name, columns: columns, limit: 3)
                let place = course.place.isEmpty ? 0 : size * 1.25 + 3
                let needed = (15 + place + size * 1.3 * Double(lines)).rounded(.up)
                rows[course.first - 1] = max(rows[course.first - 1], needed)
            }
        }
        self.init(heights: rows)
    }

    private static func lines(for name: String, columns: Int, limit: Int) -> Int {
        let text = CourseWindow.heading(name, columns: columns, maxLines: limit)
        let count = text.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + columns - 1) / columns) }
        return min(limit, max(2, count))
    }

    public static func overview(periods: Int, width: Double, days: Int, courses: [CampusCourse]) -> Self {
        var heights = Array(repeating: 54.0, count: min(max(periods, 0), 16))
        let count = min(7, max(1, days))
        let cell = CourseOverviewCell(width:(width - 12 - 36) / Double(count) - 2)
        for course in courses where course.day <= count && course.first == course.last &&
                course.first >= 1 && course.first <= heights.count {
            let lines = lines(for:course.name, columns:cell.columns, limit:3)
            let needed = (12 + Double(lines) * cell.letter * 1.3).rounded(.up)
            heights[course.first - 1] = max(heights[course.first - 1], needed)
        }
        return Self(heights: heights)
    }

    /// A shared PNG has no tap-through to the lesson's detail view. Reserve a
    /// little more room there, without making every empty period equally tall.
    static func artwork(periods: Int, columns: Int, courses: [CampusCourse]) -> Self {
        let letter = CourseArtwork.letter
        var heights = Array(repeating: CourseArtwork.base, count: min(max(periods, 0), 16))
        for course in courses where course.first == course.last && course.first >= 1 && course.first <= heights.count {
            let lines = lines(for: course.name, columns: columns, limit: 5)
            let places = course.place.isEmpty ? 0 : (course.place.count > columns || course.place.contains("\n") ? 2 : 1)
            let needed = 15 + Double(lines) * letter * 1.3 + Double(places) * (letter * 1.25 + 3)
            heights[course.first - 1] = max(heights[course.first - 1], needed.rounded(.up))
        }
        return Self(heights: heights)
    }

    private init(heights rows: [Double]) {
        heights = rows
        var starts: [Double] = [0]
        for height in rows { starts.append((starts.last ?? 0) + height) }
        offsets = starts
    }

    public func offset(at row: Double) -> Double {
        guard row.isFinite, row > 0 else { return 0 }
        guard row < Double(heights.count) else { return total }
        let index = Int(row)
        return offsets[index] + (row - Double(index)) * heights[index]
    }
}
