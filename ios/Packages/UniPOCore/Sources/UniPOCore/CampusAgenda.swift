import Foundation

public enum AppointmentSource: String, CaseIterable {
    case meetup = "搭子邀约"
    case market = "校园面交"
    case activity = "校园活动"
    case bulletin = "通知截止"
    case practice = "成长练习"
    case guide = "成长计划"
    case personal = "学期任务"
}

/// Dates are instants. Calendar rendering and coursework use the same campus time zone.
/// Members, messages, evidence and unconfirmed appointments do not belong in this projection.
public struct CampusAppointment: Hashable, Identifiable {
    /// Only the visible edition can authorize a reminder. A deadline alone
    /// cannot tell a revised bulletin or a completed-and-reopened plan apart.
    public struct Reminder: Hashable {
        public let link: CampusLink
        public let date: Date
        public let version: Int?
        public let progress: Int?
        public internal(set) var end: Date? = nil
    }
    public private(set) var reminder: Reminder?
    public let source: AppointmentSource
    public let block: StudyBlock
    public let link: CampusLink?
    public let detail: String
    public let termStart: String?
    public let completed: Bool
    public var blocksTime: Bool { source != .bulletin && !completed }
    public var id: String { block.id }

    public init(source: AppointmentSource, key: String, title: String, at: Date, end: Date? = nil,
                detail: String = "", link: CampusLink? = nil, termStart: String? = nil, completed: Bool = false) {
        self.completed = completed
        self.termStart = termStart
        self.source = source
        self.detail = detail
        self.link = link
        let seconds = end?.timeIntervalSince(at) ?? 1800
        self.block = StudyBlock(id: source.rawValue + ":" + key, title: title, start: at,
                                minutes: max(1, Int(ceil(seconds / 60))))
    }
    public static func meetup(_ post: PostView) -> Self? {
        guard let card = post.wall, card.kind == "BUDDY", card.active, let start = card.start else { return nil }
        return Self(source: .meetup, key: String(post.id), title: post.title, at: start,
                    detail: card.place ?? "", link: .post(post.id))
    }
    public static func meeting(_ item: MarketMeeting) -> Self? {
        guard item.status == "ACCEPTED", let start = ActivityTime.parse(item.meetAt) else { return nil }
        return Self(source: .market, key: String(item.id), title: item.title, at: start,
                    detail: item.place, link: .meetings(item.itemId))
    }
    public static func event(_ item: ActivityView) -> Self? {
        event(item,at:Date())
    }
    public static func event(_ item: ActivityView, at now: Date) -> Self? {
        guard item.id > 0, item.isRegistered, !item.checkinRevoked, ["OPEN","CLOSED","ONGOING"].contains(item.phase),
              let start = ActivityTime.parse(item.startsAt), let end = ActivityTime.parse(item.endsAt), end > start else { return nil }
        var row = Self(source: .activity, key: String(item.id), title: item.title, at: start, end: end,
                       detail: item.location, link: .activity(item.id))
        if item.phase != "ONGOING", !item.checkedIn, now < start {
            row.reminder = Reminder(link:.activity(item.id),date:start,version:item.version,progress:nil,end:end)
        }
        return row
    }
    public static func deadline(_ item: SchoolBulletin) -> Self? {
        deadline(item, at:Date())
    }
    public static func deadline(_ item: SchoolBulletin, at now: Date) -> Self? {
        guard item.following, item.status(at:now) == "ACTIVE", let start = BulletinDraft.parse(item.deadline) else { return nil }
        let prefix = item.checkedEdition ? "已办 · " : item.needsReview ? "新版待核对 · " : ""
        var row = Self(source: .bulletin, key: item.id, title: item.title, at: start, end:start.addingTimeInterval(60),
                       detail: prefix + item.sourceName, link: .bulletin(item.id), completed:item.checkedEdition)
        if !item.checkedEdition {
            row.reminder = Reminder(link:.bulletin(item.id),date:start,version:item.version,progress:item.progressRevision)
        }
        return row
    }
    public static func exercise(_ item: StudyProgress) -> Self? {
        guard let slot = item.obligation else { return nil }
        return Self(source: .practice, key: item.id, title: slot.title, at: slot.start, end: slot.end, link: .practice(item.id))
    }
    public static func plan(_ item: PathwayTopic) -> Self? {
        guard let plan = item.plan, plan.state == "PLANNED", let at = plan.remindAt.flatMap(BulletinDraft.parse) else { return nil }
        var row = Self(source: .guide, key: item.id, title: plan.stepNote ?? item.title, at: at, detail: item.title, link: .guide(item.id))
        row.reminder = Reminder(link:.guide(item.id),date:at,version:item.version,progress:plan.version)
        return row
    }
    public static func task(_ item: PersonalTask) -> Self? {
        guard !item.completed, let start = ActivityTime.parse(item.dueAt) else { return nil }
        return Self(source: .personal, key: String(item.id), title: item.title, at: start, detail: item.note ?? "", termStart: item.termStart)
    }
}

public struct CampusAgenda {
    public private(set) var rows: [CampusAppointment] = []
    public private(set) var unavailable = Set<AppointmentSource>()
    public private(set) var loaded = Set<AppointmentSource>()
    public init() {}

    public mutating func receive(_ source: AppointmentSource, items: [CampusAppointment]?) {
        guard let items else { unavailable.insert(source); return }
        loaded.insert(source)
        unavailable.remove(source)
        var keys = Set<String>()
        rows.removeAll { $0.source == source }
        rows += items.filter { $0.source == source && keys.insert($0.id).inserted }
        rows.sort { a,b in
            a.block.start == b.block.start ? a.id < b.id : a.block.start < b.block.start
        }
    }

    /// A confirmed cancellation need not wait for a full calendar refresh.
    /// This single update never claims that the whole source has been loaded.
    public mutating func applyActivity(id:Int64, row:CampusAppointment?) {
        guard id > 0 else { return }
        if let row, row.source != .activity || row.link != .activity(id) { return }
        rows.removeAll { $0.source == .activity && $0.link == .activity(id) }
        if let row {
            rows.append(row)
            rows.sort { $0.block.start == $1.block.start ? $0.id < $1.id : $0.block.start < $1.block.start }
        }
    }

    public func shown(on day: Date?, now: Date = Date()) -> [CampusAppointment] {
        guard let day else {
            return rows.filter { !$0.completed && ($0.source == .bulletin ? $0.block.start : $0.block.end) > now }
        }
        return rows.filter { AgendaTiming.covers(day,from:$0.block.start,to:$0.block.end) }
    }
    public func conflicts(at date: Date, minutes: Int, ignoring link: CampusLink? = nil,
                          local: [StudyBlock] = []) -> [StudyBlock] {
        let cloud = rows.filter { $0.blocksTime && (link == nil || $0.link != link) }.map(\.block)
        return (cloud + local).filter { $0.overlaps(date, minutes: minutes) }.sorted { $0.start < $1.start }
    }
}

extension ActivityPage {
    /// Do not interpret a truncated result or a malformed confirmed time as
    /// an authoritative cancellation of every reminder missing from the page.
    func agendaPage() throws -> ([CampusAppointment],String?) {
        let hasCursor = nextCursor?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false
        guard hasCursor == hasMore else { throw URLError(.cannotParseResponse) }
        let entries = try items.compactMap { event -> CampusAppointment? in
            guard event.isRegistered, !event.checkinRevoked, !["CANCELLED","ENDED"].contains(event.phase) else { return nil }
            guard let row = CampusAppointment.event(event) else { throw URLError(.cannotParseResponse) }
            return row
        }
        return (entries,hasMore ? nextCursor : nil)
    }
}

extension APIClient {
    /// Never publish a partial page as a complete schedule. Each source can fail independently.
    private func agendaPages(_ load: (String?) async throws -> ([CampusAppointment], String?)) async throws -> [CampusAppointment] {
        var cursor: String?
        var seen = Set<String>()
        var result = [CampusAppointment]()
        repeat {
            try Task.checkCancellation()
            let (items, token) = try await load(cursor)
            result += items
            if let token, !token.isEmpty {
                guard seen.insert(token).inserted, seen.count < 250 else { throw URLError(.cannotParseResponse) }
                cursor = token
            } else { cursor = nil }
        } while cursor != nil
        return result
    }
    public func appointments(_ source: AppointmentSource) async throws -> [CampusAppointment] {
        switch source {
        case .meetup:
            return try await agendaPages {
                let p = try await self.wallPosts(mode: "agenda", cursor: $0)
                return (p.items.compactMap(CampusAppointment.meetup), p.nextCursor)
            }
        case .market:
            return try await agendaPages {
                let p = try await self.marketMeetings(cursor: $0)
                return (p.items.compactMap(CampusAppointment.meeting), p.nextCursor)
            }
        case .activity:
            return try await agendaPages {
                let p = try await self.myActivities(state: "upcoming", cursor: $0, limit: 40)
                return try p.agendaPage()
            }
        case .bulletin:
            return try await agendaPages {
                let p = try await self.bulletins(cursor: $0, shelf: .following)
                return (p.items.compactMap(CampusAppointment.deadline), p.nextCursor)
            }
        case .practice:
            return try await studyWorkspace().progress.compactMap(CampusAppointment.exercise)
        case .personal:
            let current = try await termPlan(termStart: nil)
            var tasks = current.personalTasks
            if let next = current.nextTermStart { tasks += try await termPlan(termStart: next).personalTasks }
            return tasks.compactMap(CampusAppointment.task)
        case .guide:
            return try await pathways().topics.compactMap(CampusAppointment.plan)
        }
    }
}
