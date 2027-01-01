import Foundation

public struct AcademicCalendar: Decodable {
    public let schoolId: Int64
    public let schoolName, theme: String
    public let version: Int
    public let events: [Event]
    public struct Event: Decodable, Identifiable {
        public let code, title, startsOn, endsOn, sourceName, sourceUrl: String
        public var id: String { code }
    }
}

public enum BulletinShelf: String, CaseIterable, Sendable {
    case all = "ALL", due = "DUE", following = "FOLLOWING", recorded = "RECORDED", authority = "AUTHORITY", feedback = "FEEDBACK"
    public var title: String {
        switch self {
        case .all: return "全部"
        case .due: return "临近截止"
        case .following: return "关注"
        case .recorded: return "已办"
        case .authority: return "校方"
        case .feedback: return "纠错"
        }
    }
    /// The school-wide order is applied before paging on newer servers. Recheck
    /// the visible window on clock changes and when talking to a legacy server.
    public func readingOrder(_ items: [SchoolBulletin], at now: Date, searching: Bool) -> [(item:SchoolBulletin, rank:Int)] {
        let visible = items.filter { contains($0, at:now) }
        guard self == .all && !searching else { return visible.map { ($0,2) } }
        let prepared = visible.map { item -> (item:SchoolBulletin,rank:Int,due:Date) in
            let rank = item.rank(at:now)
            let due = rank == 0 ? BulletinDraft.parse(item.deadline) ?? .distantFuture : .distantFuture
            return (item,rank,due)
        }
        return prepared.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            guard lhs.rank == 0 else { return false }
            if lhs.due != rhs.due { return lhs.due < rhs.due }
            return lhs.item.id < rhs.item.id
        }.map { ($0.item,$0.rank) }
    }
    public func contains(_ item: SchoolBulletin, at now: Date) -> Bool {
        switch self {
        case .all: return true
        case .due: return item.status(at:now) == "ACTIVE" && !item.checkedEdition
        case .following: return item.following
        case .recorded: return (item.completedVersion ?? 0) > 0
        case .authority: return item.origin == "AUTHORITY"
        case .feedback: return item.feedbackCount > 0
        }
    }
}

public struct SchoolBulletin: Decodable, Identifiable {
    public let id, origin, state, title, audience, instructions, evidence: String
    public let sourceName, sourceUrl, publishedOn, deadline, changeNote, recordedAt: String
    public let version, feedbackCount: Int
    public let following, reported: Bool
    // Older servers omit these fields. Never invent a successful write on such a server.
    public let progressRevision, completedVersion: Int?
    public let completedAt: String?
    public let importance, publisherKind, publisherName: String?
    public let informational: Bool?
    public var highPriority: Bool { importance == "HIGH" }
    public var official: Bool { origin == "AUTHORITY" }
    public var informationOnly: Bool { state == "INFO" || informational == true }
    public var checkedEdition: Bool { version > 0 && completedVersion == version }
    public var needsReview: Bool {
        guard let previous = completedVersion else { return false }
        return previous > 0 && previous < version
    }

    public func status(at now: Date) -> String {
        guard state == "ACTIVE" || state == "INFO" else { return state }
        guard let end = BulletinDraft.parse(deadline) else { return "REVIEW" }
        return end > now ? state : (state == "INFO" ? "REVIEW" : "EXPIRED")
    }

    public func rank(at now: Date) -> Int {
        switch status(at:now) {
        case "ACTIVE":
            if checkedEdition { return 4 }
            if let end = BulletinDraft.parse(deadline), end.timeIntervalSince(now) <= 86400 { return 0 }
            return highPriority || needsReview ? 1 : 2
        case "INFO": return highPriority ? 1 : 3
        default: return 5
        }
    }

    /// A former high-priority notice is still readable in the archive. Its
    /// original importance must not compete with a current deadline.
    public func emphasizePriority(at now: Date) -> Bool {
        highPriority && rank(at: now) < 2
    }

    public func timeLabel(at now: Date) -> String {
        guard status(at:now) == "ACTIVE", let end = BulletinDraft.parse(deadline) else { return statusLabel(at:now) }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = BulletinDraft.schoolZone
        let days = calendar.dateComponents([.day],from:calendar.startOfDay(for:now),to:calendar.startOfDay(for:end)).day ?? 0
        switch days {
        case 0: return "今天截止"
        case 1: return "明天截止"
        default: return "还有 \(days) 天"
        }
    }

    public var source: URL? { BulletinDraft.source(sourceUrl) }

    func recordBody(_ completed: Bool, now: Date = Date()) throws -> [String:Any] {
        guard let revision = progressRevision, revision >= 0 else { throw ToolIssue("当前服务还不支持个人办理记录") }
        guard !completed || status(at:now) == "ACTIVE" else { throw ToolIssue("请核对最新通知") }
        return ["version":version, "revision":revision, "completed":completed]
    }

    public var sourceLabel: String {
        BulletinPublisher.label(origin:origin,kind:publisherKind,name:publisherName)
    }
    public func matches(_ input:String) -> Bool {
        let body = [title,sourceName,audience,instructions,evidence,publisherName ?? ""].joined(separator:" ").lowercased()
        let aliases = [["cet4","cet-4","四级","四六级","四、六级"],["cet6","cet-6","六级","四六级","四、六级"],
                       ["教资","教师资格"],["保研","推免"],["普通话","psc"],["计算机等级","ncre"]]
        return input.lowercased().split(whereSeparator:{ $0.isWhitespace }).allSatisfy { term in
            body.contains(String(term)) || aliases.contains { group in
                group.contains(String(term)) && group.contains { body.contains($0) }
            }
        }
    }
    public var statusLabel: String { statusLabel(at:Date()) }

    public func statusLabel(at now: Date) -> String {
        switch status(at:now) {
        case "ACTIVE": return "办理中"
        case "INFO": return "无办理期限"
        case "EXPIRED": return "已截止"
        case "WITHDRAWN": return "已撤回"
        default: return "等待复核"
        }
    }
}

public struct BulletinPublisher: Decodable, Identifiable, Equatable {
    public let grantId: Int64
    public let kind, name: String
    public var id: Int64 { grantId }
    public static func label(origin:String,kind:String?,name:String?) -> String {
        let role = origin == "AUTHORITY" ? "校方发布" : kind == "STUDENT" ? "学生组织" : "编辑整理"
        guard let name, !name.isEmpty else { return role }
        return role + " · " + name
    }

    /// Match the service's default signature. A student organization can only
    /// appear by explicit selection, even if it is the sole organization.
    public static func signature(official:Bool, publishers:[Self], selected:Int64?) throws -> Self {
        let role = official ? "AUTHORITY" : "EDITOR"
        if let selected {
            guard selected > 0, let active = publishers.first(where: {
                $0.grantId == selected && (official ? $0.kind == role : ["EDITOR","STUDENT"].contains($0.kind))
            }) else { throw ToolIssue("原署名已不可用，请重新选择") }
            return active
        }
        let matches = publishers.filter { $0.kind == role }
        if matches.count == 1, let match = matches.first { return match }
        return Self(grantId:0,kind:role,name:"")
    }

    public var label: String { Self.label(origin:kind,kind:kind,name:name) }
}

public struct BulletinPage: Decodable {
    public let canEdit, authority: Bool
    public let items: [SchoolBulletin]
    public let nextCursor: String?
    public var publishers: [BulletinPublisher]? = nil
}

/// Keeps a screen's loaded pages in memory only. A full refresh starts with a new window,
/// never reuses an old cursor and is published only after the last requested page arrives.
public struct BulletinWindow {
    public private(set) var items: [SchoolBulletin] = []
    public private(set) var pages = 0
    public private(set) var nextCursor: String?
    public private(set) var canEdit = false
    public private(set) var authority = false
    public private(set) var publishers: [BulletinPublisher] = []
    private var seen = Set<String>()
    private var positions = Set<String>()

    public init() {}

    public mutating func append(_ result: BulletinPage, after cursor: String?) throws {
        guard (pages == 0 && cursor == nil) || (cursor != nil && cursor == nextCursor) else {
            throw ToolIssue("列表位置已变化，请刷新")
        }
        if let next = result.nextCursor, next.isEmpty || positions.contains(next) {
            throw ToolIssue("通知列表没有更新，请刷新")
        }
        if pages > 0 && (canEdit != result.canEdit || authority != result.authority) {
            throw ToolIssue("校内身份已变化，请刷新确认")
        }
        for item in result.items where seen.insert(item.id).inserted { items.append(item) }
        canEdit = result.canEdit
        authority = result.authority
        publishers = result.canEdit ? result.publishers ?? [] : []
        nextCursor = result.nextCursor
        if let nextCursor { positions.insert(nextCursor) }
        pages += 1
    }
}

public struct BulletinDetail: Decodable {
    public let current: SchoolBulletin
    public let canEdit, authority: Bool
    public let revisions: [Revision]
    public let feedback: [String]
    public let publishers: [BulletinPublisher]?
    public struct Revision: Decodable {
        public let version: Int
        public let changeNote, state, recordedAt: String
        public let origin, publisherKind, publisherName: String?
        public var byline: String? {
            guard let origin else { return nil }
            return BulletinPublisher.label(origin:origin,kind:publisherKind,name:publisherName)
        }
    }
}

/// Editing stays tied to the notice that was on screen at the first meaningful
/// keystroke. A reload can change the edition, but it cannot approve a new one.
public struct BulletinFeedbackDraft: Equatable, Sendable {
    public static let limit = 400
    public private(set) var message = ""
    public private(set) var version: Int?
    private var noticeID = ""
    private var owner = ""

    public init() {}

    public func belongs(to id: String, owner: String) -> Bool {
        version != nil && noticeID == id && self.owner == owner
    }

    public mutating func write(_ text: String, on item: SchoolBulletin, owner: String) {
        guard !owner.isEmpty, !item.id.isEmpty, item.version > 0, item.state != "WITHDRAWN",
              version == nil || belongs(to: item.id, owner: owner) else { return }
        message = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            version = nil
            noticeID = ""
            self.owner = ""
        } else if version == nil {
            version = item.version
            noticeID = item.id
            self.owner = owner
        }
    }

    public mutating func confirmEdition(_ item: SchoolBulletin, owner: String) {
        guard let version, item.version > version, item.state != "WITHDRAWN",
              belongs(to: item.id, owner: owner) else { return }
        self.version = item.version
    }

    public func canSubmit(_ item: SchoolBulletin, owner: String) -> Bool {
        belongs(to: item.id, owner: owner) && version == item.version
            && item.state != "WITHDRAWN" && message.utf16.count <= Self.limit
    }

    public func received(_ item: SchoolBulletin, owner: String) -> Bool {
        item.reported && canSubmit(item, owner: owner)
    }
}

public struct BulletinDraft: Codable, Equatable {
    public let id: String
    public let version: Int
    public let expectedSchoolId: Int64?
    public var title, audience, instructions, evidence, sourceName, sourceUrl, changeNote: String
    public var publishedOn: Date
    public var deadline: Date
    public var state: String
    public var highPriority: Bool
    public var publisherGrantId: Int64?

    public static var schoolZone: TimeZone { TimeZone(identifier: "Asia/Shanghai") ?? .gmt }

    private static var day: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = schoolZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private static func formatted(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"zh_CN")
        formatter.calendar = Calendar(identifier:.gregorian)
        formatter.timeZone = schoolZone
        formatter.dateFormat = format
        return formatter.string(from:date)
    }

    public static func campusStamp(_ date: Date) -> String {
        formatted(date,"yyyy年M月d日 HH:mm")
    }

    public static func compactDeadline(_ date: Date) -> (time:String,day:String) {
        (formatted(date,"HH:mm"),formatted(date,"M月d日 EEEE"))
    }

    public static func parse(_ value: String) -> Date? {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    public init(_ original: SchoolBulletin? = nil, schoolId:Int64? = nil) {
        id = original?.id ?? UUID().uuidString.lowercased()
        version = original?.version ?? 0
        expectedSchoolId = schoolId
        title = original?.title ?? ""
        audience = original?.audience ?? ""
        instructions = original?.instructions ?? ""
        evidence = original?.evidence ?? ""
        sourceName = original?.sourceName ?? ""
        sourceUrl = original?.sourceUrl ?? ""
        changeNote = original == nil ? "首次发布" : ""
        switch original?.state {
        case nil, "ACTIVE": state = "ACTIVE"
        case "INFO": state = "INFO"
        case "REVIEW" where original?.informationOnly == true: state = "INFO"
        default: state = "REVIEW"
        }
        highPriority = original?.highPriority == true
        publishedOn = original.flatMap { Self.day.date(from: $0.publishedOn) } ?? Date()
        deadline = original.flatMap { Self.parse($0.deadline) } ?? Date().addingTimeInterval(86400)
    }

    public static func source(_ value: String) -> URL? {
        guard let url = URL(string:value), url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host, !host.isEmpty, !host.lowercased().hasSuffix(".invalid") else { return nil }
        return url
    }

    public var ready: Bool {
        [title, audience, instructions, evidence, sourceName, sourceUrl, changeNote]
            .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        && Self.source(sourceUrl) != nil
        && (!(state == "ACTIVE" || state == "INFO") || deadline > Date())
    }

    public var hasContent: Bool {
        version > 0 || [title,audience,instructions,evidence,sourceName,sourceUrl]
            .contains { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty } ||
            (!changeNote.isEmpty && changeNote != "首次发布")
    }

    public func verify(school:Int64,original:SchoolBulletin?) throws {
        guard school > 0, expectedSchoolId == school else {
            throw ToolIssue("学校已变化，请返回起草学校核对原稿。")
        }
        guard version == 0 ? original == nil : (original?.id == id && original?.version == version) else {
            throw ToolIssue("通知已有更新，请核对新版。原稿仍保留在本机。")
        }
    }

    var body: [String: Any] {
        var value: [String:Any] = ["version": version, "title": title, "audience": audience, "instructions": instructions,
         "evidence": evidence, "sourceName": sourceName, "sourceUrl": sourceUrl,
         "changeNote": changeNote, "state": state, "publishedOn": Self.day.string(from: publishedOn),
         "importance": highPriority ? "HIGH" : "NORMAL",
         "deadline": ISO8601DateFormatter().string(from: deadline)]
        if let publisherGrantId { value["publisherGrantId"] = publisherGrantId }
        if let expectedSchoolId { value["expectedSchoolId"] = expectedSchoolId }
        return value
    }
}

extension APIClient {
    public func academicCalendar() async throws -> AcademicCalendar {
        try await request(path: "school-calendar")
    }

    public func bulletins(cursor: String? = nil, shelf: BulletinShelf = .all, search: String = "") async throws -> BulletinPage {
        let phrase = search.trimmingCharacters(in:.whitespacesAndNewlines)
        if !phrase.isEmpty {
            guard phrase.utf16.count <= 60 else { throw ToolIssue("搜索词请控制在 60 字以内") }
            var form: [String:Any] = ["text":phrase]
            if let cursor { form["cursor"] = cursor }
            return try await request(path:"bulletins/search",method:"POST",
                                     query:[.init(name:"shelf",value:shelf.rawValue)],body:form)
        }
        var query = cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
        if shelf == .all { query.append(URLQueryItem(name:"priority",value:"true")) }
        else { query.append(URLQueryItem(name:"shelf",value:shelf.rawValue)) }
        return try await request(path: "bulletins", query: query)
    }

    public func bulletin(id: String) async throws -> BulletinDetail {
        try await request(path: "bulletins/\(id)")
    }

    public func saveBulletin(_ draft: BulletinDraft) async throws -> BulletinDetail {
        guard let school = draft.expectedSchoolId, school > 0 else { throw ToolIssue("请重新核对起草学校。") }
        return try await request(path: "bulletins/\(draft.id)", method: "PUT", body: draft.body)
    }

    public func followBulletin(id: String, enabled: Bool) async throws -> BulletinDetail {
        try await request(path: "bulletins/\(id)/follow", method: "PUT",
                          query: [.init(name: "enabled", value: String(enabled))])
    }

    public func recordBulletin(_ item: SchoolBulletin, completed: Bool) async throws -> BulletinDetail {
        let body = try item.recordBody(completed)
        return try await request(path: "bulletins/\(item.id)/progress", method: "PUT", body:body)
    }

    public func correctBulletin(_ item: SchoolBulletin, message: String) async throws -> BulletinDetail {
        try await request(path: "bulletins/\(item.id)/feedback", method: "POST",
                          body: ["version": item.version, "message": message])
    }
}
