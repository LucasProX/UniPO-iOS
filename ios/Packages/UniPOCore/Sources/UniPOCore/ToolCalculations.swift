import Foundation

public struct ToolIssue: LocalizedError {
    public let errorDescription: String?
    public init(_ reason: String) { errorDescription = reason }
}

/// Page numbers in the editor are one-based. Omitted pages are deleted from the exported copy only.
public enum ToolPages {
    public static func order(_ text: String, count: Int) throws -> [Int] {
        guard (1...80).contains(count) else { throw ToolIssue("请导入 1 到 80 页材料") }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return Array(1...count) }
        var result = [Int]()
        for range in cleaned.replacingOccurrences(of: "，", with: ",").components(separatedBy: ",") {
            let parts = range.components(separatedBy: "-").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count <= 2, let start = Int(parts[0]), let end = Int(parts.last ?? ""),
                  (1...count).contains(start), (1...count).contains(end) else {
                throw ToolIssue("页码须在 1 到 \(count) 之间，例如 1,3-5 或 3-1")
            }
            for page in stride(from: start, through: end, by: start <= end ? 1 : -1) {
                guard !result.contains(page) else { throw ToolIssue("第 \(page) 页已选择，请去掉重复页码") }
                result.append(page)
            }
        }
        return result
    }
}

public enum ToolScale: String, CaseIterable {
    case gradePoint = "直接填绩点"
    case bands = "百分制分段"
    case linear = "百分制线性"

    public func points(_ grade: Double) -> Double {
        switch self {
        case .gradePoint: return grade
        case .linear: return grade < 60 ? 0 : min(4, (grade - 50) / 10)
        case .bands:
            switch grade {
            case 90...: return 4
            case 85...: return 3.7
            case 82...: return 3.3
            case 78...: return 3
            case 75...: return 2.7
            case 72...: return 2.3
            case 68...: return 2
            case 64...: return 1.5
            case 60...: return 1
            default: return 0
            }
        }
    }
}

public struct ToolGrades {
    public let credits: Double
    public let weightedMean: Double
    public let gpa: Double

    public init(rows: [(credits: Double, grade: Double)], scale: ToolScale) throws {
        let limit: Double = scale == .gradePoint ? 5 : 100
        guard !rows.isEmpty, rows.allSatisfy({ $0.credits >= 0.01 && $0.credits <= 1000 && (0...limit).contains($0.grade) }) else {
            throw ToolIssue("请填写有效学分（0.01 至 1000）和成绩（0 到 \(Int(limit))）")
        }
        credits = rows.reduce(0) { $0 + $1.credits }
        weightedMean = rows.reduce(0) { $0 + $1.credits * $1.grade } / credits
        gpa = rows.reduce(0) { $0 + $1.credits * scale.points($1.grade) } / credits
    }

    /// Values above the maximum indicate an unreachable target. Never silently round them down.
    public func required(target: Double, remaining: Double) throws -> Double {
        guard target.isFinite, (0...5).contains(target), remaining >= 0.01, remaining <= 1000 else {
            throw ToolIssue("请填写目标绩点和剩余学分")
        }
        return max(0, ((credits + remaining) * target - credits * gpa) / remaining)
    }

    public static func examScore(coursework: Double, examWeight: Double, goal: Double) throws -> Double {
        guard (0...100).contains(coursework), (0...100).contains(goal), (0.01...100).contains(examWeight) else {
            throw ToolIssue("分数为百分制，期末占比须在 0.01% 至 100% 之间")
        }
        let fraction = examWeight / 100
        return max(0, (goal - coursework * (1 - fraction)) / fraction)
    }
}

public enum ToolHousehold {
    public struct Transfer: Equatable {
        public let from: String
        public let to: String
        public let cents: Int
    }

    public static func members(_ value: String) throws -> [String] {
        let names = value.components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: ",，、")))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard (1...200).contains(names.count) else { throw ToolIssue("请输入 1 至 200 个名字") }
        guard Set(names).count == names.count else { throw ToolIssue("名字不能重复，同名可加编号") }
        return names
    }

    public static func rotation(names: [String], day: Int, count: Int) throws -> [String] {
        guard !names.isEmpty, day >= 0, count > 0, count <= names.count else { throw ToolIssue("检查日期和每天人数") }
        return (0..<count).map { names[(day % names.count * count + $0) % names.count] }
    }

    public static func cents(_ input: String) throws -> Int {
        let value = input.trimmingCharacters(in: .whitespaces)
        let pieces = value.components(separatedBy: ".")
        guard pieces.count <= 2, let major = Int(pieces[0]), (0...1_000_000).contains(major),
              !pieces[0].isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else {
            throw ToolIssue("金额须为 0 至 100 万元的数字")
        }
        let fraction = pieces.count == 2 ? pieces[1] : ""
        guard fraction.count <= 2, let minor = Int((fraction + "00").prefix(2)),
              major < 1_000_000 || minor == 0 else { throw ToolIssue("金额最多保留两位小数，单人最多 100 万元") }
        return major * 100 + minor
    }

    /// Split in cents, allocating at most one rounding cent to the first participants.
    public static func settle(names: [String], paid: [Int]) throws -> [Transfer] {
        guard names.count == paid.count, (2...200).contains(names.count), Set(names).count == names.count,
              paid.allSatisfy({ (0...100_000_000).contains($0) }) else {
            throw ToolIssue("至少两位不同的参与者，每人填写一笔垫付金额")
        }
        let total = paid.reduce(0, +)
        let share = total / names.count
        let remainder = total % names.count
        var balance = paid.enumerated().map { $0.element - share - ($0.offset < remainder ? 1 : 0) }
        var transfers: [Transfer] = []
        for payer in names.indices where balance[payer] < 0 {
            for receiver in names.indices where balance[receiver] > 0 {
                let amount = min(-balance[payer], balance[receiver])
                transfers.append(Transfer(from: names[payer], to: names[receiver], cents: amount))
                balance[payer] += amount
                balance[receiver] -= amount
                if balance[payer] == 0 { break }
            }
        }
        return transfers
    }
}

public enum ToolDates {
    public static func days(from: Date, to: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from),
                                to: calendar.startOfDay(for: to)).day ?? 0
    }

    /// The first occurrence defines week one, so biweekly courses work for both odd and even weeks.
    public static func occurrence(first: Date, last: Date, intervalWeeks: Int,
                                  on day: Date, calendar: Calendar = .current) -> Bool {
        let offset = days(from: first, to: day, calendar: calendar)
        return (1...2).contains(intervalWeeks) && offset >= 0 &&
            days(from: day, to: last, calendar: calendar) >= 0 && offset % (7 * intervalWeeks) == 0
    }

    public struct Course {
        public let first: Date
        public let last: Date
        public let interval: Int
        public let minutes: Int

        public init(first: Date, last: Date, interval: Int, minutes: Int) {
            self.first = first
            self.last = last
            self.interval = interval
            self.minutes = minutes
        }

        /// Today's lesson in a date-based schedule, using the same school clock as a term.
        public func remainingStart(at now: Date, calendar: Calendar = StudyClock.calendar) -> Date? {
            guard minutes > 0, ToolDates.occurrence(first: first, last: last, intervalWeeks: interval,
                                                     on: now, calendar: calendar) else { return nil }
            let time = calendar.dateComponents([.hour, .minute], from: first)
            guard let start = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                            second: 0, of: now),
                  start.addingTimeInterval(Double(minutes) * 60) > now else { return nil }
            return start
        }
    }

    /// Weekly and fortnightly patterns repeat after fourteen days. Endpoints that just touch are allowed.
    public static func conflict(_ a: Course, _ b: Course, calendar: Calendar = .current) -> Bool {
        func start(_ c: Course) -> Int {
            calendar.component(.hour, from: c.first) * 60 + calendar.component(.minute, from: c.first)
        }
        guard start(a) < start(b) + b.minutes, start(b) < start(a) + a.minutes else { return false }
        let first = max(a.first, b.first)
        for offset in 0..<14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: first) else { continue }
            if occurrence(first: a.first, last: a.last, intervalWeeks: a.interval, on: day, calendar: calendar),
               occurrence(first: b.first, last: b.last, intervalWeeks: b.interval, on: day, calendar: calendar) {
                return true
            }
        }
        return false
    }
}
