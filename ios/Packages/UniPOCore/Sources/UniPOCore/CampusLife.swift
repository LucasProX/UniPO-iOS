import Foundation

public enum CampusKind: String, Codable, Sendable {
    case poll = "POLL", cat = "CAT", dish = "DISH", place = "PLACE"
    case entry = "ENTRY", story = "STORY", review = "REVIEW"

    public var categories: [String] {
        switch self {
        case .poll: return ["投票", "猫咪评选", "摄影", "歌手", "宿舍", "运动", "志愿", "社团招新", "挑战"]
        case .cat: return ["在校", "需要救助", "寻找领养", "已领养"]
        case .dish: return ["正餐", "夜宵", "新生推荐", "本周新品", "小吃"]
        case .place: return ["打印", "充电", "自习", "取快递", "补卡", "雨天路线", "办事", "其他"]
        case .entry: return ["作品"]
        case .story: return ["故事", "救助进展", "寻找领养", "已领养"]
        case .review: return ["评价"]
        }
    }

    public var child: CampusKind? {
        switch self {
        case .poll: return .entry
        case .cat: return .story
        case .dish: return .review
        default: return nil
        }
    }

    public var isPublicBoard: Bool {
        switch self {
        case .poll, .cat, .dish, .place: return true
        case .entry, .story, .review: return false
        }
    }
}

/// Canonical request identity. Do not include the student's text in task diagnostics.
public struct CampusQuery: Hashable, CustomStringConvertible, CustomDebugStringConvertible, Sendable {
    public let text: String
    public init(_ text: String = "") {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public var description: String { "CampusQuery(private)" }
    public var debugDescription: String { description }
    public var problem: String? {
        if text.unicodeScalars.count > 60 { return "关键词最多 60 个字。" }
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return "请去掉关键词里的换行或控制字符。"
        }
        return nil
    }
}

public struct CampusChoicePreview: Codable, Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let points: Int64?
}

/// A list row can only navigate to the poll. It never supplies a vote target.
public enum CampusBallotTeaser: Equatable, Sendable {
    case options(titles: [String], more: Int)
    case winner(title: String, points: Int64, tiedCount: Int)
    case noVotes
}

public enum PollAudience: String, Codable, CaseIterable, Identifiable, Sendable {
    case school = "SCHOOL", college = "COLLEGE", major = "MAJOR"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .school: return "全校"
        case .college: return "学院"
        case .major: return "专业"
        }
    }
    public func target(_ profile: UserProfile?) -> Int64? {
        switch self {
        case .school: return profile?.schoolId
        case .college: return profile?.collegeId
        case .major: return profile?.majorId
        }
    }
    public func detail(_ profile: UserProfile?) -> String {
        switch self {
        case .school: return "本校同学"
        case .college: return profile?.college ?? "本学院同学"
        case .major: return profile?.major ?? "本专业同学"
        }
    }
}

public struct CampusItem: Codable, Identifiable, Hashable, Sendable {
    public let id: Int64
    public let parentId: Int64?
    public let kind: CampusKind
    public let category: String
    public let title: String
    public let subtitle: String?
    public let body: String
    public let imageUrl: String?
    public let latitude: Double?
    public let longitude: Double?
    public let priceCents: Int?
    public let waitMinutes: Int?
    public let rating: Int?
    public let endsAt: String?
    public let status: String
    public let decision: String?
    public let points: Int
    public let samples: Int
    public let mine: Bool
    public let voted: Bool
    public let closed: Bool
    public let flagged: Bool
    public let reasons: [String]
    public let submittedAt: String
    public let publishedAt: String?
    public var bundledOption: Bool?
    public var options: [String]?
    public var imageId: Int64?
    public var choiceUnavailable: Bool?
    public var choicePreview: [CampusChoicePreview]?
    public var scope: PollAudience? = nil
    public var scopeId: Int64? = nil
    public var audience: PollAudience { scope ?? .school }
    public var restrictedPoll: Bool { audience != .school }
    public func allowsParticipation(_ profile: UserProfile?) -> Bool {
        if !restrictedPoll { return true }
        return scopeId != nil && audience.target(profile) == scopeId
    }

    /// Pre-flag servers copied the poll's deadline to each built-in option.
    /// Independent entries always require a description and have no deadline.
    public var isPreset: Bool {
        kind == .entry && (bundledOption ?? (endsAt != nil || body.isEmpty))
    }
    public var canWithdraw: Bool {
        mine && (status == "PENDING" || live) && !isPreset
    }
    public var canResubmitPoll: Bool {
        mine && kind == .poll && ["WITHDRAWN","REJECTED","REMOVED"].contains(status)
    }
    public var canSortSubmissions: Bool {
        kind == .poll && category != "投票" && live && !closed
    }

    public var live: Bool { status == "LIVE" }
    public var fixedBallot: Bool { kind == .poll && parentId == nil && category == "投票" }
    /// The detail contract predates blind voting. Do not present its live
    /// scores or offer a text export until this voter has made a choice.
    public var showsChoiceTotals: Bool {
        kind == .poll && live && (!fixedBallot || closed || voted || choiceUnavailable == true)
    }

    public var teaser: CampusBallotTeaser? {
        guard live, fixedBallot, let options = choicePreview, !options.isEmpty,
              options.count <= 8, Set(options.map(\.id)).count == options.count,
              options.allSatisfy({ $0.id > 0 && !$0.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty })
        else { return nil }
        let ordered = options.sorted { $0.id < $1.id }
        if !closed {
            return .options(titles:ordered.prefix(2).map(\.title), more:max(0,ordered.count - 2))
        }
        guard ordered.allSatisfy({ ($0.points ?? -1) >= 0 }),
              let high = ordered.compactMap(\.points).max() else { return nil }
        if high == 0 { return points == 0 ? .noVotes : nil }
        let leaders = ordered.filter { $0.points == high }
        guard points > 0, let first = leaders.first else { return nil }
        return .winner(title:first.title, points:high, tiedCount:leaders.count)
    }

    /// Fixed options keep their creation order while voting, even after a
    /// refresh changes every score. Open submissions keep the chosen sort.
    public func displayedChildren(_ choices: [CampusItem]) -> [CampusItem] {
        guard fixedBallot && !closed else { return choices }
        var seen = Set<Int64>()
        return choices.filter {
            $0.id > 0 && $0.kind == .entry && $0.parentId == id &&
            ($0.live || (status == "PENDING" && $0.status == "BUNDLED")) && seen.insert($0.id).inserted
        }.sorted { $0.id < $1.id }
    }
    public func ballotClosed(at now:Date) -> Bool {
        guard kind == .poll else { return closed }
        guard !closed, let end = endsAt.flatMap(BulletinDraft.parse) else { return true }
        return end <= now
    }
    public var acceptsChildren: Bool { live && !ballotClosed(at:Date()) && kind.child != nil && category != "投票" }
    public var averageRating: Double? {
        kind == .dish && samples > 0 ? Double(points) / Double(samples) : nil
    }
    public var statusText: String {
        switch status {
        case "PENDING", "BUNDLED": return "待审核"
        case "LIVE": return closed ? "已截止" : "已发布"
        case "REJECTED": return "已退回"
        case "WITHDRAWN": return "已撤回"
        default: return "已下架"
        }
    }
}

public struct CampusStanding: Identifiable, Sendable {
    public let choice: CampusItem
    public let rank: Int?
    public let tied: Bool
    public var id: Int64 { choice.id }
    public var medal: Bool { rank.map { $0 <= 3 } ?? false }
    public var caption: String {
        guard let rank else { return "未获票" }
        return (tied ? "并列" : "") + "第 \(rank) 名"
    }

    public static func results(ballot:Int64,choices:[CampusItem]) -> [Self] {
        var seen = Set<Int64>()
        let rows = choices.filter { $0.id > 0 && $0.kind == .entry && $0.live && $0.parentId == ballot && seen.insert($0.id).inserted }
            .sorted { $0.points == $1.points ? $0.id < $1.id : $0.points > $1.points }
        var rank = 0
        return rows.enumerated().map { index, item in
            let previous = index > 0 && rows[index-1].points == item.points
            let next = index + 1 < rows.count && rows[index+1].points == item.points
            if !previous { rank = index + 1 }
            return Self(choice:item,rank:item.points > 0 ? rank : nil,tied:item.points > 0 && (next || previous))
        }
    }

    /// Share the same visible standings as the results page. Do not expose the
    /// reader's own choice, hidden entries or an unconfirmed final result.
    public static func summary(for ballot: CampusItem, choices: [CampusItem], at now: Date) -> String? {
        guard ballot.showsChoiceTotals, ballot.closed || !ballot.ballotClosed(at: now) else { return nil }
        if ballot.fixedBallot && !ballot.closed {
            let options = ballot.displayedChildren(choices)
            guard !options.isEmpty else { return nil }
            let title = ["UniPO · \(ballot.title)", "当前票数 · 共 \(ballot.points) 票"]
            return (title + options.map { "\($0.title) · \($0.points) 票" }).joined(separator: "\n")
        }
        let rows = results(ballot: ballot.id, choices: choices).prefix(10)
        guard !rows.isEmpty else { return nil }
        let phase = ballot.closed ? "最终结果" : "当前票数"
        let title = ["UniPO · \(ballot.title)", "\(phase) · 共 \(ballot.points) 票 · 可见前 \(rows.count) 项"]
        let lines = rows.map { row in
            let choice = row.choice
            return "\(row.caption) · \(choice.title) · \(choice.points) 票"
        }
        return (title + lines).joined(separator: "\n")
    }
}

/// Deadline on the device stops new votes immediately. Only the server may
/// confirm a result, including an early close or a withdrawn personal choice.
public enum CampusBallotPhase: Equatable, Sendable {
    case unavailable, open, voted, removedChoice, verifying, finished

    public var label: String {
        switch self {
        case .unavailable: return "未开放"
        case .open: return "进行中"
        case .voted: return "已投票"
        case .removedChoice: return "已投选项不可见"
        case .verifying: return "待核对结果"
        case .finished: return "已结束"
        }
    }
}

public extension CampusItem {
    func ballotPhase(at now: Date) -> CampusBallotPhase {
        guard kind == .poll, live else { return .unavailable }
        if closed { return .finished }
        if ballotClosed(at:now) { return .verifying }
        if choiceUnavailable == true { return .removedChoice }
        return voted ? .voted : .open
    }

    func canSupport(_ option: CampusItem, at now: Date) -> Bool {
        ballotPhase(at:now) == .open && option.kind == .entry && option.parentId == id &&
            option.id > 0 && option.live && !option.voted
    }

    func matchesBallot(_ query: String) -> Bool {
        guard kind == .poll && live else { return false }
        let word = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let fields = [title,subtitle ?? "",category,body == CampusDraft.pollNote ? "" : body]
        return word.isEmpty || fields.contains(where:{ $0.range(of:word,options:.caseInsensitive) != nil })
    }
}

public struct CampusPage: Decodable, Sendable {
    public let items: [CampusItem]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int
    public let canReview: Bool
}

/// Assemble a replacement off-screen on return from a detail. Always follow
/// the fresh cursors: a voted poll may have moved and entries can disappear.
public struct CampusBoardPages: Sendable {
    public private(set) var items = [CampusItem]()
    public private(set) var cursor: String?
    public private(set) var depth = 0
    public private(set) var canReview = false
    private var ids = Set<Int64>()
    private var cursors = Set<String>()

    public init() {}

    public mutating func append(_ page:CampusPage, kind:CampusKind, scope:String) throws {
        if scope == "queue" && !page.canReview {
            self = Self()
            throw ToolIssue("当前没有校园审核权限。")
        }
        guard page.hasMore == (page.nextCursor != nil) else { throw URLError(.cannotParseResponse) }
        if let next = page.nextCursor, next.isEmpty || !cursors.insert(next).inserted {
            throw URLError(.cannotParseResponse)
        }
        for entry in page.items where entry.id > 0 {
            if scope.isEmpty && (!entry.live || entry.kind != kind || entry.parentId != nil) { continue }
            if ids.insert(entry.id).inserted { items.append(entry) }
        }
        cursor = page.nextCursor
        canReview = page.canReview
        depth += 1
    }

    @MainActor public static func reload(kind:CampusKind, scope:String, depth:Int,
                                         fetch:(String?) async throws -> CampusPage) async throws -> Self {
        var fresh = Self()
        repeat {
            try Task.checkCancellation()
            let page = try await fetch(fresh.cursor)
            try Task.checkCancellation()
            try fresh.append(page,kind:kind,scope:scope)
        } while fresh.depth < depth && fresh.cursor != nil
        return fresh
    }
}

/// 图片仅传当前账号上传的媒体 id，公开点位以外的投稿一律剥离坐标。
public struct CampusDraft: Codable, Equatable, Sendable {
    public static let pollNote = "每人一票，确认后不可更改。"
    public var quickPoll: Bool { kind == .poll && category == "投票" }
    public func previewIssue(choices: [String], deadline: Date, now: Date = Date()) -> String? {
        guard quickPoll else { return nil }
        if title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return "先写下投票题目，再填写选项。" }
        if title.utf16.count > 80 || body.utf16.count > 1200 { return "题目最多 80 字，说明最多 1200 字。" }
        let filled = choices.filter { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }.count
        if filled < 2 { return "还需填写 \(2 - filled) 个选项。" }
        if filled < choices.count { return "还有空选项，请填写或移除。" }
        if !Self.validChoices(choices) { return "每项最多 60 字，选项不能重复。" }
        if deadline <= now { return "截止时间已过，请重新选择。" }
        return nil
    }
    public static func validChoices(_ choices:[String]) -> Bool {
        let clean = choices.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
        return (2...8).contains(clean.count) && Set(clean).count == clean.count &&
            clean.allSatisfy { !$0.isEmpty && $0.utf16.count <= 60 }
    }
    public let kind: CampusKind
    public let parentId: Int64?
    public var category: String
    public var title = ""
    public var subtitle: String?
    public var body = ""
    public var imageId: Int64?
    public var latitude: Double?
    public var longitude: Double?
    public var priceCents: Int?
    public var waitMinutes: Int?
    public var rating: Int?
    public var endsAt: String?
    public var options: [String]?
    public var scope: PollAudience?
    public var scopeId: Int64?
    public var audience: PollAudience { scope ?? .school }

    /// Changing the visibility never republishes an already uploaded photograph.
    /// The next send uses a fresh upload under the newly selected scope.
    public mutating func address(_ level: PollAudience, target: Int64?) throws {
        guard kind == .poll, let target, target > 0 else { throw ToolIssue("请先补全学校、学院或专业") }
        guard audience != level || scopeId != target else { return }
        if audience != level || (level != .school && scopeId != target) { imageId = nil }
        scope = level
        scopeId = target
    }

    public func accepts(_ profile: UserProfile?) -> Bool {
        if scope == nil { return scopeId == nil }
        guard kind == .poll, let scopeId, scopeId > 0 else { return false }
        return audience.target(profile) == scopeId
    }

    public init(kind: CampusKind, parentId: Int64? = nil) {
        self.kind = kind
        self.parentId = parentId
        self.category = kind.categories[0]
    }

    public static func price(_ input: String) -> Int? {
        let cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.range(of: #"^[0-9]{1,4}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let number = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
              number > 0, number <= 1000 else { return nil }
        return NSDecimalNumber(decimal: number * 100).intValue
    }

    func payload() throws -> [String: Any] {
        guard scope == nil && scopeId == nil || kind == .poll && scope != nil && (scopeId ?? 0) > 0 else {
            throw ToolIssue("请选择有效的投票范围")
        }
        var copy = self
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if quickPoll && copy.body.isEmpty { copy.body = Self.pollNote }
        if kind == .poll {
            copy.options = options?.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            if quickPoll || !(copy.options ?? []).isEmpty {
                guard Self.validChoices(copy.options ?? []) else { throw ToolIssue("请设置 2 至 8 个不重复的选项") }
            }
        }
        if kind != .place { copy.latitude = nil; copy.longitude = nil }
        if kind != .dish { copy.waitMinutes = nil; copy.priceCents = nil }
        if kind != .poll { copy.endsAt = nil; copy.options = nil }
        if kind != .review { copy.rating = nil }
        let json = try JSONEncoder().encode(copy)
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw APIError.invalidURL }
        return object
    }
}

public struct CampusYear: Codable, Sendable {
    public let year: Int
    public let attended: Int
    public let mutual: Int
    public let completed: Int
    public let stories: Int
    public let badges: Int
    public let replies: Int

    public enum Field: String, CaseIterable, Identifiable, Sendable {
        case attended = "到场活动", mutual = "新增互关", completed = "完成事项"
        case stories = "发布故事", badges = "主线徽章", replies = "回应同学"
        public var id: String { rawValue }
    }

    public func count(_ field: Field) -> Int {
        switch field {
        case .attended: return attended
        case .mutual: return mutual
        case .completed: return completed
        case .stories: return stories
        case .badges: return badges
        case .replies: return replies
        }
    }

    public func selected(_ fields: Set<Field>) -> [Field] {
        Field.allCases.filter { fields.contains($0) }
    }
}

public extension APIClient {
    func campusPage(kind: CampusKind, parentId: Int64? = nil, mode: String = "latest",
                    tag: String? = nil, cursor: String? = nil, q: String? = nil) async throws -> CampusPage {
        var query = [URLQueryItem(name: "kind", value: kind.rawValue), URLQueryItem(name: "mode", value: mode)]
        if let parentId { query.append(URLQueryItem(name: "parentId", value: String(parentId))) }
        if let tag { query.append(URLQueryItem(name: "tag", value: tag)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let q, kind.isPublicBoard, parentId == nil, !["queue","mine"].contains(mode.lowercased()) {
            let keyword = CampusQuery(q)
            if let problem = keyword.problem { throw ToolIssue(problem) }
            if !keyword.text.isEmpty { query.append(URLQueryItem(name:"q",value:keyword.text)) }
        }
        return try await request(path: "campus/entries", query: query)
    }

    func campusItem(_ id: Int64) async throws -> CampusItem {
        try await request(path: "campus/entries/\(id)")
    }

    func submitCampus(_ draft: CampusDraft, expectedSchoolId: Int64,
                      expectedRevision: UInt64? = nil) async throws -> CampusItem {
        let route = draft.audience == .school ? "campus/entries" : "campus/entries/scoped-poll"
        let payload = try draft.payload()
        let fence = try await checkPublication([draft.title,draft.subtitle ?? "",draft.body] + (draft.options ?? []),
                                               school:expectedSchoolId,revision:expectedRevision)
        return try await createInSchool(route,body:payload,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:fence)
    }

    func voteCampus(_ id: Int64) async throws -> CampusItem {
        try await request(path: "campus/entries/\(id)/vote", method: "POST")
    }

    func reviewCampus(_ id: Int64, action: String, reason: String) async throws -> CampusItem {
        try await request(path: "campus/entries/\(id)/review", method: "POST",
                          body: ["action": action, "reason": reason])
    }

    func flagCampus(_ id: Int64, reason: String) async throws -> Bool {
        try await request(path: "campus/entries/\(id)/flag", method: "POST", body: ["reason": reason])
    }

    func campusYear(_ year: Int, term: String = "year") async throws -> CampusYear {
        guard ["year", "spring", "autumn"].contains(term) else { throw URLError(.badURL) }
        let report: CampusYear = try await request(path:"campus/year/\(year)",query:[URLQueryItem(name:"term",value:term)],
                                                  headers:["Cache-Control":"no-store"])
        guard report.year == year, CampusYear.Field.allCases.allSatisfy({ report.count($0) >= 0 }) else {
            throw URLError(.cannotParseResponse)
        }
        return report
    }
}
