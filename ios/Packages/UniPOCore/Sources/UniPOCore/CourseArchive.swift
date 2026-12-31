import Foundation

/// Stored by the same owner-scoped, file-protected update as the current timetable.
/// Keep encoded copies opaque until a student opens a specific preview.
public struct CourseRevision: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let date: Date
    public let reason: String
    public let activeName: String
    public let termCount: Int
    public let courseCount: Int
    fileprivate let body: Data

    fileprivate init(_ value: CampusSchedule, reason: String, date: Date) throws {
        id = UUID()
        self.date = date
        self.reason = reason
        activeName = value.current.name
        termCount = value.terms.count
        courseCount = value.terms.reduce(0) { $0 + $1.courses.count }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        body = try encoder.encode(value)
    }
}

public struct CourseDelta: Equatable, Sendable {
    public enum Direction: String, CaseIterable, Sendable {
        case add = "新增", remove = "移除", update = "调整"
    }

    public let title, before, after, addedWeeks, removedWeeks: String
    public var direction: Direction { before.isEmpty ? .add : after.isEmpty ? .remove : .update }

    fileprivate init(_ title: String, _ before: String, _ after: String,
                     added: String = "", removed: String = "") {
        self.title = title
        self.before = before
        self.after = after
        addedWeeks = added
        removedWeeks = removed
    }
}

public struct CourseRestorePreview: Identifiable, Sendable {
    public var id: UUID { revision.id }
    public let revision: CourseRevision
    public let target: CampusSchedule
    public let changes: [CourseDelta]
    fileprivate let original: CampusSchedule

    fileprivate init(_ revision: CourseRevision, current: CampusSchedule) throws {
        self.revision = revision
        let value = try JSONDecoder().decode(CampusSchedule.self, from: revision.body)
        try value.validate()
        try current.validate()
        target = value
        original = current
        changes = current.changes(to: value)
    }
}

public struct CourseArchive: Codable, Sendable {
    public private(set) var entries = [CourseRevision]()
    public init() {}

    public mutating func save(before old: CampusSchedule, after new: CampusSchedule,
                              reason: String = "更新课表前", date: Date = Date()) throws {
        try old.validate()
        try new.validate()
        guard !old.sameRecords(as: new) else { return }
        try remember(old, reason: reason, date: date)
    }

    public func preview(id: UUID, current: CampusSchedule) throws -> CourseRestorePreview {
        guard let revision = entries.first(where: { $0.id == id }) else { throw ToolIssue("这份历史版本已移除") }
        return try CourseRestorePreview(revision, current: current)
    }

    @discardableResult public mutating func restore(_ plan: CourseRestorePreview, current: CampusSchedule,
                                                   date: Date = Date()) throws -> CampusSchedule {
        guard current == plan.original, entries.contains(plan.revision) else {
            throw ToolIssue("课表或历史版本已更改，请重新核对")
        }
        guard !plan.changes.isEmpty else { throw ToolIssue("这份课表与当前版本相同") }
        try remember(current, reason: "恢复历史版本前", date: date, excluding: plan.id)
        return plan.target
    }

    public mutating func remove(id: UUID) { entries.removeAll { $0.id == id } }
    public mutating func clear() { entries.removeAll() }

    private mutating func remember(_ book: CampusSchedule, reason: String, date: Date,
                                   excluding: UUID? = nil) throws {
        let head = try CourseRevision(book, reason: reason, date: date)
        var saved = [head]
        var total = head.body.count
        for item in entries where item.id != excluding {
            if saved.contains(where: { $0.id == item.id || $0.body == item.body }) { continue }
            if saved.count >= 5 || total + item.body.count > 1_000_000 { break }
            saved.append(item)
            total += item.body.count
        }
        entries = saved
    }
}

private extension CampusSchedule {
    func sameRecords(as new: CampusSchedule) -> Bool {
        guard terms.count == new.terms.count else { return false }
        return terms.allSatisfy { old in
            guard var other = new.terms.first(where: { $0.id == old.id }) else { return false }
            if old == other { return true }
            var first = old
            first.courses.sort { $0.id < $1.id }
            other.courses.sort { $0.id < $1.id }
            return first == other
        }
    }

    func changes(to new: CampusSchedule) -> [CourseDelta] {
        var result = [CourseDelta]()
        if active != new.active { result.append(CourseDelta("使用中的学期", current.name, new.current.name)) }
        let ids = terms.map(\.id) + new.terms.map(\.id).filter { id in !terms.contains(where: { $0.id == id }) }
        for id in ids {
            let previous = terms.first { $0.id == id }
            let next = new.terms.first { $0.id == id }
            let prefix = ids.count > 1 ? (next?.name ?? previous?.name ?? "") + " · " : ""
            if previous?.name != next?.name || previous?.start != next?.start || previous?.length != next?.length {
                result.append(CourseDelta("学期", previous?.summary ?? "", next?.summary ?? ""))
            }
            if let a = previous?.hours, let b = next?.hours, a != b {
                for i in 0..<max(a.count, b.count) {
                    let lhs = i < a.count ? a[i].durationText : ""
                    let rhs = i < b.count ? b[i].durationText : ""
                    if lhs != rhs { result.append(CourseDelta(prefix + "第 \(i + 1) 节作息", lhs, rhs)) }
                }
            }
            let left = previous?.courses ?? []
            let right = next?.courses ?? []
            let from = Dictionary(uniqueKeysWithValues: left.map { ($0.id, $0) })
            let to = Dictionary(uniqueKeysWithValues: right.map { ($0.id, $0) })
            for key in left.map(\.id) + right.map(\.id).filter({ from[$0] == nil }) {
                let a = from[key], b = to[key]
                if a == b { continue }
                var title = a?.name ?? b?.name ?? ""
                if let a, let b, a.name != b.name { title += " → " + b.name }
                var added = "", removed = ""
                if let a, let b, let previous, let next, previous.start == next.start {
                    added = next.deltaLabel(course: b, weeks: Set(b.weeks).subtracting(a.weeks))
                    removed = previous.deltaLabel(course: a, weeks: Set(a.weeks).subtracting(b.weeks))
                }
                result.append(CourseDelta(prefix + title, a?.detail(b) ?? "", b?.detail(a) ?? "",
                                          added: added, removed: removed))
            }
        }
        return result
    }
}

private extension CampusPeriod {
    var durationText: String { start + "–" + end }
}

private extension CampusTerm {
    var summary: String { "\(name) · \(start) 起 · \(length) 周 · \(courses.count) 项" }

    func deltaLabel(course: CampusCourse, weeks: Set<Int>) -> String {
        guard let index = weeks.first else { return "" }
        if weeks.count > 1 {
            var group = course
            group.weeks = weeks.sorted()
            return "第 " + group.weekLabel
        }
        let day = monday(index).addingTimeInterval(86400 * Double(course.day - 1))
        let parts = StudyClock.calendar.dateComponents([.month, .day], from: day)
        return "第 \(index) 周 · \(parts.month ?? 1)月\(parts.day ?? 1)日 \(hours[course.first - 1].start)"
    }
}

private extension CampusCourse {
    func detail(_ other: CampusCourse?) -> String {
        let time = first == last ? "\(first)" : "\(first)–\(last)"
        var fields = ["周" + CampusTerm.weekdays[day - 1], "第 \(time) 节", weekLabel]
        if !place.isEmpty { fields.append(place) }
        if let other {
            if teacher != other.teacher { fields.append(teacher.isEmpty ? "未填教师" : teacher) }
            if lead != other.lead { fields.append(lead < 0 ? "不提醒" : lead == 0 ? "上课时提醒" : "提前 \(lead) 分钟提醒") }
            if color != other.color { fields.append("颜色 \(color + 1)") }
            if notes != other.notes { fields.append(notes.isEmpty ? "无备注" : notes) }
        }
        return fields.joined(separator: " · ")
    }
}
