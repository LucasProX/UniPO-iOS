import Foundation

/// Only counts and timing belong on the profile. The reader, roster and verification views
/// re-authorize separately and never obtain private details from a navigational snapshot.
public struct LetterLoad: Decodable, Sendable {
    public let waiting: Int
    public let held: Int
    public let handled: Int
    public let firstDeadline: String?
    public var tray: LetterTray { held > 0 ? .held : .waiting }
    public var callToAction: String { held > 0 ? "继续审阅" : waiting > 0 ? "审来信" : "进入信箱" }
}

public struct IdentityLoad: Decodable, Sendable {
    public let pending: Int
    public let active: Int
    public let expiring: Int
    public var mode: String { pending > 0 ? "pending" : expiring > 0 ? "expiring" : "active" }
}

public struct OrganizerLoad: Decodable, Sendable {
    public struct Event: Decodable, Sendable, Identifiable, Hashable {
        public let id: Int64
        public let title: String
        public let startsAt: String
        public let endsAt: String
        public let registered: Int
        public let waiting: Int
        public let pending: Int
        public let checkinOpen: Bool
        public var callToAction: String { checkinOpen ? "签到码" : pending > 0 ? "审报名" : "看名单" }
    }
    public let upcoming: Int
    public let pending: Int
    public let items: [Event]
}

public struct DeskLoads: Sendable {
    public let letters: LetterLoad?
    public let identities: IdentityLoad?
    public let events: OrganizerLoad?

    public init(letters: LetterLoad? = nil, identities: IdentityLoad? = nil, events: OrganizerLoad? = nil) {
        self.letters = letters
        self.identities = identities
        self.events = events
    }

    public enum Route: Identifiable, Sendable, Hashable {
        case letters(LetterTray), applications(String), event(OrganizerLoad.Event), publish
        public var id: String {
            switch self {
            case .letters(let tray): return "letter-\(tray.rawValue)"
            case .applications(let mode): return "role-\(mode)"
            case .event(let task): return "event-\(task.id)"
            case .publish: return "publish"
            }
        }
    }

    public var primary: Route? {
        if let letters, letters.held > 0 { return .letters(.held) }
        if let event = events?.items.first, event.checkinOpen { return .event(event) }
        if let identities, identities.pending > 0 || identities.expiring > 0 { return .applications(identities.mode) }
        if let letters, letters.waiting > 0 { return .letters(.waiting) }
        if let event = events?.items.first { return .event(event) }
        if let identities { return .applications(identities.mode) }
        if letters != nil { return .letters(.waiting) }
        if events != nil { return .publish }
        return nil
    }
}

public extension Capabilities {
    var workTitle: String {
        if platformRole == "ADMIN" { return "平台工作台" }
        let current = Set((grants ?? []).filter { $0.current(at: Date()) }.map(\.role))
        if current.isEmpty && !currentTeams.isEmpty { return "组织工作台" }
        guard current.count == 1, let job = current.first else { return "我的工作台" }
        switch job {
        case "LETTER_REVIEWER": return "表白墙工作台"
        case "STUDENT_UNION": return "校学生会工作台"
        case "COLLEGE_UNION": return "院学生会工作台"
        case "CLUB_LEAD": return "社团工作台"
        case "MAJOR_REP": return "专业联络台"
        case "SCHOOL_AUTHORITY": return "校方工作台"
        case "MODERATOR": return "内容审核台"
        case "SCHOOL_EDITOR", "CONTENT_EDITOR": return "编辑工作台"
        case "MENTOR": return "专业指南工作台"
        default: return "我的工作台"
        }
    }
}

public extension APIClient {
    func letterLoad() async throws -> LetterLoad {
        try await request(path:"governance/letters/summary")
    }
    func identityLoad() async throws -> IdentityLoad {
        try await request(path:"governance/applications/summary")
    }
    func organizerLoad() async throws -> OrganizerLoad {
        try await request(path:"activities/organizer-tasks")
    }

    func deskLoads(for access: Capabilities, school: Int64?) async -> DeskLoads {
        guard access.hasDesk, school != nil else { return DeskLoads() }
        async let letters: LetterLoad? = access.atSchool("letter.review",school) ? try? letterLoad() : nil
        async let identities: IdentityLoad? = access.atSchool("student.verify",school) ? try? identityLoad() : nil
        async let events: OrganizerLoad? = access.has("activity.publish") || access.platformRole == "ADMIN" ? try? organizerLoad() : nil
        return await DeskLoads(letters:letters,identities:identities,events:events)
    }
}
