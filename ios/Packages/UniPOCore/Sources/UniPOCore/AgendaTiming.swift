import Foundation

public enum AgendaTiming {
    public static func covers(_ day: Date, from start: Date, to end: Date) -> Bool {
        guard end > start, let range = StudyClock.calendar.dateInterval(of:.day,for:day) else { return false }
        return start < range.end && end > range.start
    }

    public static func selectedDay(_ chosen: Date, from start: Date, to end: Date) -> Date {
        covers(chosen,from:start,to:end) ? chosen : start
    }

    public static func continuation(on day: Date?, from start: Date, to end: Date) -> String? {
        guard let day, covers(day,from:start,to:end),
              let range = StudyClock.calendar.dateInterval(of:.day,for:day), start < range.start else { return nil }
        if end >= range.end { return "全天进行中" }
        let clock = StudyClock.calendar.dateComponents([.hour,.minute],from:end)
        return String(format:"持续至 %02d:%02d",clock.hour ?? 0,clock.minute ?? 0)
    }

    public static func validPlan(_ at: Date, now: Date = Date()) -> Bool {
        guard let upper = StudyClock.calendar.date(byAdding:.year,value:5,to:now) else { return false }
        return at > now && at <= upper
    }

    public static func fire(at date: Date, lead: Int, now: Date = Date()) -> Date? {
        guard lead >= 0 else { return nil }
        let at = date.addingTimeInterval(-Double(lead)*60)
        return at > now ? at : nil
    }

    public static func valid(at date: Date, lead: Int?, now: Date = Date()) -> Bool {
        guard let lead else { return true }
        return fire(at:date,lead:lead,now:now) != nil
    }

    /// Preserve custom and expired settings so a menu never shows an untrue default.
    public static func options(at date: Date, selected: Int?, now: Date = Date()) -> [Int] {
        var list: [Int] = [0,5,10,15,30,60,1440].filter { valid(at:date,lead:$0,now:now) }
        if let selected, selected >= 0, !list.contains(selected) { list.append(selected); list.sort() }
        return list
    }

    public static func label(_ lead:Int?) -> String {
        guard let lead, lead >= 0 else { return "不提醒" }
        if lead == 0 { return "准时" }
        if lead % 1440 == 0 { return "提前 \(lead/1440) 天" }
        if lead % 60 == 0 { return "提前 \(lead/60) 小时" }
        return "提前 \(lead) 分钟"
    }
}

/// A device projection for a single account, API root and school. No names,
/// text, original posts or personal notes are copied to the reminder file.
public struct AgendaReminders: Codable, Equatable, Sendable {
    public struct Target: Hashable, Sendable {
        public let key: String
        public init?(_ link: CampusLink?) {
            switch link {
            case .guide(let id) where !id.isEmpty: key = "guide." + id
            case .bulletin(let id) where !id.isEmpty: key = "bulletin." + id
            case .activity(let id) where id > 0: key = "activity." + String(id)
            default: return nil
            }
        }
    }

    public struct Slot: Codable, Equatable, Sendable {
        public let id: UUID
        public let lead: Int
        public var date: Date
        public var active: Bool
        public internal(set) var edition: Int? = nil
    }

    public struct Fire: Equatable, Sendable {
        public let id: UUID
        public let at: Date
    }

    private var records: [String:Slot] = [:]
    public init() {}
    public subscript(_ target: Target) -> Slot? { records[target.key] }
    public var hasActivityReminder: Bool { records.keys.contains { $0.hasPrefix("activity.") } }

    public func resolves(_ id:UUID, at second:Int64) -> Bool {
        records.values.contains { slot in
            guard slot.id == id, slot.active, slot.lead >= 0 else { return false }
            let fire = slot.date.timeIntervalSince1970 - Double(slot.lead)*60
            return Int64(exactly:fire.rounded(.towardZero)) == second
        }
    }

    public mutating func set(_ target: Target, date: Date, lead: Int?, replacing expected: Slot?,
                             now: Date = Date(), edition: Int? = nil) throws {
        guard records[target.key] == expected else { throw ToolIssue("提醒已在其他页面调整，请返回核对") }
        guard let lead else { records[target.key] = nil; return }
        guard AgendaTiming.valid(at:date,lead:lead,now:now) else {
            throw ToolIssue("提醒时间已过，请换个时间或选择不提醒")
        }
        records[target.key] = Slot(id:expected?.id ?? UUID(),lead:lead,date:date,active:true,edition:edition)
    }

    /// Changing a note or rescheduling the server plan is independent from
    /// changing notification preferences in another calendar window.
    public mutating func applyPlan(_ target: Target, date: Date?, selected: Int?, original: Slot?,
                                   now: Date = Date()) throws {
        guard let date else { records[target.key] = nil; return }
        if selected != original?.lead {
            try set(target,date:date,lead:selected,replacing:original,now:now)
            return
        }
        guard let latest = records[target.key] else { return }
        try set(target,date:date,lead:latest.lead,replacing:latest,now:now)
    }

    public mutating func reconcile(_ target: Target, date: Date?, active: Bool, forget: Bool = false) {
        guard !forget else { records[target.key] = nil; return }
        guard var prior = records[target.key] else { return }
        if let date { prior.date = date }
        prior.active = active && date != nil
        records[target.key] = prior
    }

    public mutating func reconcileActivity(_ value: ActivityView, now:Date = Date()) {
        guard let key = Target(.activity(value.id)), let saved = records[key.key] else { return }
        if let prior = saved.edition, (value.version ?? -1) < prior { return }
        let current = CampusAppointment.event(value,at:now)
        moveActivity(key,to:current?.reminder)
    }

    private mutating func moveActivity(_ target: Target, to reminder: CampusAppointment.Reminder?) {
        guard var prior = records[target.key] else { return }
        guard let reminder else { records[target.key] = nil; return }
        if let version = prior.edition, (reminder.version ?? -1) < version { return }
        prior.date = reminder.date
        prior.edition = reminder.version
        prior.active = true
        records[target.key] = prior
    }

    /// Only a full successful refresh can suspend items missing from a source.
    public mutating func reconcile(_ agenda: CampusAgenda) {
        if agenda.loaded.contains(.activity) && !agenda.unavailable.contains(.activity) {
            var missing = Set(records.keys.filter { $0.hasPrefix("activity.") })
            for row in agenda.rows where row.source == .activity {
                guard let target = Target(row.link), missing.remove(target.key) != nil else { continue }
                moveActivity(target,to:row.reminder)
            }
            for key in missing { records[key] = nil }
        }
        for source in [AppointmentSource.bulletin,.guide] where agenda.loaded.contains(source) && !agenda.unavailable.contains(source) {
            let prefix = source == .guide ? "guide." : "bulletin."
            for key in Array(records.keys) where key.hasPrefix(prefix) { records[key]?.active = false }
            for row in agenda.rows where row.source == source {
                if let target = Target(row.link), target.key.hasPrefix(prefix) {
                    reconcile(target,date:row.block.start,active:!row.completed)
                }
            }
        }
    }

    public func pending(now: Date = Date()) -> [Fire] {
        records.values.compactMap { row -> Fire? in
            guard row.active, let at = AgendaTiming.fire(at:row.date,lead:row.lead,now:now) else { return nil }
            return Fire(id:row.id,at:at)
        }.sorted { $0.at == $1.at ? $0.id.uuidString < $1.id.uuidString : $0.at < $1.at }
    }
}

/// Keep reminder writes separate from the tool library. A change in a nested
/// calendar sheet must not invalidate an unrelated open timetable edit.
public struct AgendaReminderFile: Equatable {
    public let owner: Int64
    public let school: Int64
    private let file: URL

    public init?(base: URL, owner: Int64?, school: Int64?, folder: URL? = nil) {
        guard let owner, owner > 0, let school, school > 0 else { return nil }
        self.owner = owner
        self.school = school
        file = Self.directory(base:base,owner:owner,folder:folder).appendingPathComponent("\(school).json")
    }

    private static func directory(base: URL, owner: Int64, folder: URL?) -> URL {
        let root = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let server = Data(base.absoluteString.utf8).base64EncodedString().replacingOccurrences(of:"/",with:"_")
        return root.appendingPathComponent("UniPO-DeviceReminders",isDirectory:true)
            .appendingPathComponent("\(server)-\(owner)",isDirectory:true)
    }

    public func load() throws -> AgendaReminders {
        do { return try JSONDecoder().decode(AgendaReminders.self,from:Data(contentsOf:file)) }
        catch let issue as CocoaError where issue.code == .fileReadNoSuchFile { return AgendaReminders() }
        catch { throw ToolIssue("暂时无法读取本机提醒，请解锁设备后重试") }
    }

    @discardableResult @MainActor public func update(_ edit: (inout AgendaReminders) throws -> Void) throws -> Bool {
        let previous = try load()
        var value = previous
        try edit(&value)
        guard value != previous else { return false }
        do {
            var parent = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
            let bytes = try JSONEncoder().encode(value)
            #if os(iOS)
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try parent.setResourceValues(options)
            try bytes.write(to:file,options:[.atomic,.completeFileProtection])
            #else
            try bytes.write(to:file,options:.atomic)
            #endif
            return true
        } catch { throw ToolIssue("未能保存本机提醒，请检查设备空间后重试") }
    }

    public static func clear(base: URL, owner: Int64, folder: URL? = nil) throws {
        guard owner > 0 else { return }
        let root = directory(base:base,owner:owner,folder:folder)
        if FileManager.default.fileExists(atPath:root.path) { try FileManager.default.removeItem(at:root) }
    }
}
