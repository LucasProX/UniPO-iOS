import Foundation
import Observation

public struct ActivityOrganizer: Codable, Hashable {
    public let id: Int64
    public let uid: String
    public let nickname: String
    public let avatarUrl: String?
    public let role: String?
}

public struct ActivityAttendee: Codable, Hashable {
    public let uid: String
    public let nickname: String
    public let avatarUrl: String?
}

public struct ActivityView: Codable, Identifiable, Hashable {
    public let id: Int64
    public let title: String
    public let category: String
    public let coverUrl: String?
    public let description: String
    public let notice: String?
    public let location: String
    public let startsAt: String
    public let endsAt: String
    public let signupDeadline: String
    public let organizerName: String
    public let organizer: ActivityOrganizer?
    public let audienceScope: String
    public let audienceLabel: String
    public let capacity: Int?
    public let registeredCount: Int
    public let waitlistCount: Int
    public let waitlistEnabled: Bool
    public let rewardXp: Int
    public let rewardCoins: Int
    /** OPEN / CLOSED / ONGOING / ENDED / CANCELLED，由服务端计算。 */
    public let phase: String
    /** NONE / REGISTERED / WAITLISTED / CANCELLED */
    public let myStatus: String
    public let myWaitlistPosition: Int?
    public let eligible: Bool
    public let ineligibleReason: String?
    public let recentAttendees: [ActivityAttendee]
    public let checkedIn: Bool
    public let checkedInAt: String?
    /** 开始前 30 分钟到结束为签到时间窗。 */
    public let checkinOpen: Bool
    /** 发布者本人或管理员，可以打开签到码页面。 */
    public let canManage: Bool
    public let requireApproval: Bool
    public let cancelReason: String?
    /** 组织者撤销了我的签到；撤销后不能再签到。 */
    public let checkinRevoked: Bool
    public var teamId: Int64? = nil
    public var teamPowers: [String]? = nil
    public var disqualifiedReason: String? = nil
    /// 旧服务未提供活动内容版本。报名名单和签到变化不应改变此值。
    public var version: Int? = nil
    public var isDisqualified: Bool { myStatus == "DISQUALIFIED" }
    public func allows(_ power: StudentPower) -> Bool {
        canManage || (teamId != nil && teamPowers?.contains(power.rawValue) == true)
    }

    public var isPending: Bool { myStatus == "PENDING" }
    public var isRejected: Bool { myStatus == "REJECTED" }

    public var isRegistered: Bool { myStatus == "REGISTERED" }
    public var isWaitlisted: Bool { myStatus == "WAITLISTED" }
    public var isFull: Bool { capacity.map { registeredCount >= $0 } ?? false }
    /// 审核制的申请不占名额。审批通过时才需要空位。
    public var acceptsApplications: Bool {
        phase == "OPEN" && (requireApproval || !isFull || waitlistEnabled)
    }
    public var canEdit: Bool { canManage && (phase == "OPEN" || phase == "CLOSED") }
    public var canCancel: Bool { canManage && ["OPEN", "CLOSED", "ONGOING"].contains(phase) }
    public var canDisplayCheckin: Bool { allows(.checkin) && ["OPEN", "CLOSED", "ONGOING"].contains(phase) }

    /// 切换报名、签到或结束状态以服务端为准，只用本机时间安排下一次核对。
    public func refreshInterval(now: Date = Date()) -> TimeInterval {
        let start = ActivityTime.parse(startsAt)
        let changes = [ActivityTime.parse(signupDeadline), start?.addingTimeInterval(-1800),
                       start, ActivityTime.parse(endsAt)]
        let interval = changes.compactMap { $0?.timeIntervalSince(now) }.filter { $0 > 0 }.min()
        return max(1, min((interval ?? 60) + 0.5, (canManage || teamPowers?.isEmpty == false) ? 30 : 60))
    }
    public var hasReward: Bool { rewardXp > 0 || rewardCoins > 0 }

    public var categoryLabel: String { ActivityCategory(rawValue: category)?.label ?? "活动" }

    public var phaseLabel: String {
        switch phase {
        case "OPEN": return "报名中"
        case "CLOSED": return "报名已截止"
        case "ONGOING": return "进行中"
        case "ENDED": return "已结束"
        case "CANCELLED": return "已取消"
        default: return ""
        }
    }
}

public struct ActivityCheckinResult: Codable {
    public let activity: ActivityView
    public let alreadyCheckedIn: Bool
    public let rewardXp: Int
    public let rewardCoins: Int
}

public struct ActivityOrganizerCheckin: Codable {
    public let qrPayload: String
    public let code: String
    public let refreshAfterSeconds: Int
    public let windowOpen: Bool
    public let windowOpensAt: String?
    public let windowClosesAt: String?
    public let checkedInCount: Int
    public let registeredCount: Int

    /// The active reply must refer to this event. A suspended request cannot extend the QR lifetime.
    public func visibleSeconds(for activityID: Int64, now: Date, requestDuration: TimeInterval) -> TimeInterval {
        guard windowOpen, requestDuration.isFinite, requestDuration >= 0,
              let link = CheckinLink(string: qrPayload), link.activityID == activityID,
              code.utf8.count == 4, code.utf8.allSatisfy({ (48...57).contains($0) }),
              let opening = windowOpensAt.flatMap(BulletinDraft.parse), opening <= now,
              let closing = windowClosesAt.flatMap(BulletinDraft.parse), now < closing else { return 0 }
        let remaining = Double(min(30, refreshAfterSeconds)) - requestDuration
        return max(0, min(remaining, closing.timeIntervalSince(now)))
    }
}

/// 现场二维码内容：`unipo://checkin?activity=12&token=...`。系统相机扫到会打开 App，App 内扫码也走同一个解析。
public struct CheckinLink: Equatable {
    public let activityID: Int64
    public let token: String

    public init?(url: URL) {
        guard url.scheme == "unipo", url.host == "checkin", url.path.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil, url.port == nil,
              !url.absoluteString.contains("%"), url.absoluteString.utf8.count < 192,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 2,
              let value = items.first(where: { $0.name == "activity" })?.value,
              let id = Int64(value), id > 0, String(id) == value,
              let token = items.first(where: { $0.name == "token" })?.value,
              token.utf8.count == 22, token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        activityID = id
        self.token = token
    }

    public init?(string: String) {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }
}

public struct WalletLedgerEntry: Codable, Identifiable, Hashable {
    public let id: Int64
    public let amount: Int
    public let balanceAfter: Int
    public let sourceType: String
    public let sourceId: Int64?
    public let reason: String
    public let createdAt: String?
}

public struct WalletView: Codable {
    public let balance: Int
    public let earnedToday: Int
    public let dailyCap: Int
    public let entries: [WalletLedgerEntry]
    public let nextCursor: String?
    public let hasMore: Bool
}

public struct ActivityRosterEntry: Codable, Identifiable, Hashable {
    public var id: Int64 { registrationId }
    public let registrationId: Int64
    public let uid: String
    public let nickname: String
    public let avatarUrl: String?
    public let college: String?
    public let major: String?
    public let grade: String?
    /** REGISTERED / WAITLISTED / PENDING / CANCELLED / REJECTED */
    public let status: String
    public let queuedAt: String?
    public let checkedInAt: String?
    public let checkinMethod: String?
    public let rewardXpGranted: Int
    public let rewardCoinsGranted: Int
    public let checkinRevokedAt: String?
    public let revokeReason: String?
    public let revocable: Bool
    public var mine: Bool? = nil
    public var eligibilityVersion: Int? = nil
    public let profileAvailable: Bool

    // Older services do not return profileAvailable. An explicitly masked
    // registration must not retain personal fields even in a stale payload.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        registrationId = try c.decode(Int64.self,forKey:.registrationId)
        let available = try c.decodeIfPresent(Bool.self,forKey:.profileAvailable) ?? true
        profileAvailable = available
        status = try c.decode(String.self,forKey:.status)
        uid = available ? try c.decode(String.self,forKey:.uid) : ""
        nickname = available ? try c.decode(String.self,forKey:.nickname) : "资料暂不可用"
        avatarUrl = available ? try c.decodeIfPresent(String.self,forKey:.avatarUrl) : nil
        college = available ? try c.decodeIfPresent(String.self,forKey:.college) : nil
        major = available ? try c.decodeIfPresent(String.self,forKey:.major) : nil
        grade = available ? try c.decodeIfPresent(String.self,forKey:.grade) : nil
        queuedAt = available ? try c.decodeIfPresent(String.self,forKey:.queuedAt) : nil
        checkedInAt = available ? try c.decodeIfPresent(String.self,forKey:.checkedInAt) : nil
        checkinMethod = available ? try c.decodeIfPresent(String.self,forKey:.checkinMethod) : nil
        rewardXpGranted = available ? try c.decode(Int.self,forKey:.rewardXpGranted) : 0
        rewardCoinsGranted = available ? try c.decode(Int.self,forKey:.rewardCoinsGranted) : 0
        checkinRevokedAt = available ? try c.decodeIfPresent(String.self,forKey:.checkinRevokedAt) : nil
        revokeReason = available ? try c.decodeIfPresent(String.self,forKey:.revokeReason) : nil
        revocable = available ? try c.decode(Bool.self,forKey:.revocable) : false
        mine = available ? try c.decodeIfPresent(Bool.self,forKey:.mine) : nil
        eligibilityVersion = available ? try c.decodeIfPresent(Int.self,forKey:.eligibilityVersion) : nil
    }

    public var statusLabel: String {
        if !profileAvailable { return "资料暂不可用" }
        if checkinRevokedAt != nil { return "签到已撤销" }
        if checkedInAt != nil { return "已签到" }
        switch status {
        case "REGISTERED": return "未签到"
        case "WAITLISTED": return "候补中"
        case "PENDING": return "待审核"
        case "REJECTED": return "未通过"
        case "DISQUALIFIED": return "资格已取消"
        case "CANCELLED": return "已取消"
        default: return "状态待确认"
        }
    }
}

public struct ActivityRosterPage: Codable {
    public let items: [ActivityRosterEntry]
    public let nextCursor: String?
    public let hasMore: Bool
    public let registeredCount: Int
    public let waitlistCount: Int
    public let pendingCount: Int
    public let checkedInCount: Int
    public var canManage: Bool? = nil
    public var teamPowers: [String]? = nil
    public var beforeStart: Bool? = nil

    public func allows(_ power: StudentPower) -> Bool {
        canManage == true || teamPowers?.contains(power.rawValue) == true
    }
    public func canDisqualify(_ row: ActivityRosterEntry) -> Bool {
        row.profileAvailable && allows(.roster) && allows(.disqualify) && beforeStart == true && row.mine == false &&
        row.eligibilityVersion != nil && row.checkedInAt == nil && row.checkinRevokedAt == nil &&
        (row.status == "REGISTERED" || row.status == "WAITLISTED")
    }

    public func canReview(_ row: ActivityRosterEntry) -> Bool {
        row.profileAvailable && allows(.roster) && allows(.review) && beforeStart == true && row.mine == false && row.status == "PENDING"
    }
    public func canRevokeCheckin(_ row: ActivityRosterEntry) -> Bool {
        row.profileAvailable && canManage == true && row.mine == false && row.revocable &&
        row.checkedInAt != nil && row.checkinRevokedAt == nil
    }
}

/// 逐页复核已展开的名单。合并前校验访问范围，避免把上个任职或旧的报名版本带进新名单。
public struct ActivityRosterWindow {
    public private(set) var page: ActivityRosterPage?
    public private(set) var entries: [ActivityRosterEntry] = []
    public private(set) var depth = 0
    private var indices: [Int64: Int] = [:]
    private var cursors = Set<String>()

    public init() {}

    public func containsCurrent(_ target: ActivityRosterEntry) -> Bool {
        guard let index = indices[target.id] else { return false }
        let row = entries[index]
        return row.profileAvailable && target.profileAvailable && row.uid == target.uid && row.mine == false && target.mine == false &&
            row.eligibilityVersion == target.eligibilityVersion && row.status == target.status &&
            row.checkedInAt == target.checkedInAt && row.checkinRevokedAt == target.checkinRevokedAt &&
            row.revocable == target.revocable
    }

    public mutating func append(_ result: ActivityRosterPage) throws {
        guard result.allows(.roster) else {
            throw APIError.server(code: "FORBIDDEN", message: "当前没有查看名单的权限。", status: 403)
        }
        if let page {
            guard page.hasMore, page.canManage == result.canManage,
                  Set(page.teamPowers ?? []) == Set(result.teamPowers ?? []), page.beforeStart == result.beforeStart else {
                throw APIError.server(code: "CONFLICT", message: "活动状态或权限已变化，请刷新名单。", status: 409)
            }
        }
        if result.hasMore {
            guard let cursor = result.nextCursor, !cursor.isEmpty, cursors.insert(cursor).inserted else {
                throw APIError.server(code: "CONFLICT", message: "名单已变化，请刷新后再试。", status: 409)
            }
        }
        for row in result.items {
            if let index = indices[row.id] { entries[index] = row }
            else { indices[row.id] = entries.count; entries.append(row) }
        }
        depth += 1
        page = result
    }
}

/// 编辑活动只发送改动过的字段；名额为空表示改为不限。
public struct UpdateActivityInput {
    /// 打开表单时的原始版本。保存前刷新名单不能替换它。
    public let version: Int?
    public var title: String
    /// nil 保留原图，空字符串移除。避免未动封面时回写旧 URL。
    public var coverUrl: String?
    public var location: String
    public var description: String
    public var notice: String
    public var startsAt: Date
    public var endsAt: Date
    public var signupDeadline: Date
    public var capacity: Int?

    public init(activity: ActivityView) {
        version = activity.version
        title = activity.title
        location = activity.location
        description = activity.description
        notice = activity.notice ?? ""
        startsAt = ActivityTime.parse(activity.startsAt) ?? Date()
        endsAt = ActivityTime.parse(activity.endsAt) ?? Date()
        signupDeadline = ActivityTime.parse(activity.signupDeadline) ?? Date()
        capacity = activity.capacity
    }

    var body: [String: Any] {
        var value: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "location": location.trimmingCharacters(in: .whitespacesAndNewlines),
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "notice": notice.trimmingCharacters(in: .whitespacesAndNewlines),
            "startsAt": ActivityTime.iso(startsAt),
            "endsAt": ActivityTime.iso(endsAt),
            "signupDeadline": ActivityTime.iso(signupDeadline)
        ]
        if let coverUrl { value["coverUrl"] = coverUrl }
        if let version { value["version"] = version }
        if let capacity { value["capacity"] = capacity } else { value["clearCapacity"] = true }
        return value
    }
}

public struct CancelActivityInput {
    public let reason: String
    public let version: Int?
    public init(reason: String, version: Int? = nil) {
        self.reason = reason
        self.version = version
    }
    var body: [String: Any] {
        var value: [String: Any] = ["reason": reason.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let version { value["version"] = version }
        return value
    }
}

public struct AppNotification: Codable, Identifiable, Hashable {
    public let id: Int64
    public let category: String
    public let type: String
    public let title: String
    public let body: String
    public let activityId: Int64?
    public var read: Bool
    public let createdAt: String?
    /// 与帖子相关的通知（关注的人发帖等）。
    public let postId: Int64?
    public let bulletinId: String?
    public var target: String?
    public var destination: CampusLink? { target.flatMap(URL.init(string:)).flatMap(CampusLink.init(url:)) }
}

public struct AppNotificationPage: Codable {
    public let items: [AppNotification]
    public let nextCursor: String?
    public let hasMore: Bool
    public let unreadCount: Int
}

public struct ActivityPage: Codable {
    public let items: [ActivityView]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int
}

public struct ActivityOrganizerProfile: Codable, Equatable, Sendable {
    public let canPublish: Bool
    public let level: String?
    public let allowedScopes: [String]
    public let collegeId: Int64?
    public let collegeName: String?
    public let majorId: Int64?
    public let majorName: String?
    public let maxRewardXp: Int
    public let maxRewardCoins: Int
}

public struct CreateActivityInput: Codable, Equatable, Sendable {
    public var title = ""
    public var coverUrl: String?
    public var category = "LECTURE"
    public var organizerName = ""
    public var teamId: Int64?
    public var description = ""
    public var notice = ""
    public var location = ""
    public var startsAt: Date
    public var endsAt: Date
    public var signupDeadline: Date
    public var audienceScope = "SCHOOL"
    public var audienceCollegeId: Int64?
    public var audienceMajorId: Int64?
    public var audienceEntryYear: Int?
    public var capacity: Int?
    public var waitlistEnabled = true
    public var rewardXp = 0
    public var rewardCoins = 0
    public var requireApproval = false

    public init(now: Date = Date()) {
        let start = ActivityTime.calendar.date(byAdding: .day, value: 3, to: now) ?? now
        startsAt = start
        endsAt = start.addingTimeInterval(2 * 3600)
        signupDeadline = start.addingTimeInterval(-3600)
    }

    var body: [String: Any] {
        var value: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "category": category,
            "description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            "location": location.trimmingCharacters(in: .whitespacesAndNewlines),
            "startsAt": ActivityTime.iso(startsAt),
            "endsAt": ActivityTime.iso(endsAt),
            "signupDeadline": ActivityTime.iso(signupDeadline),
            "audienceScope": audienceScope,
            "waitlistEnabled": waitlistEnabled,
            "rewardXp": rewardXp,
            "rewardCoins": rewardCoins,
            "requireApproval": requireApproval
        ]
        let name = organizerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            value["coverUrl"] = url
        }
        if let teamId {
            value["teamId"] = teamId
            value["rewardXp"] = 0
            value["rewardCoins"] = 0
        } else if !name.isEmpty {
            value["organizerName"] = name
        }
        let noticeText = notice.trimmingCharacters(in: .whitespacesAndNewlines)
        if !noticeText.isEmpty { value["notice"] = noticeText }
        if let audienceCollegeId { value["audienceCollegeId"] = audienceCollegeId }
        if let audienceMajorId { value["audienceMajorId"] = audienceMajorId }
        if let audienceEntryYear { value["audienceEntryYear"] = audienceEntryYear }
        if let capacity { value["capacity"] = capacity }
        return value
    }
}

/// 活动时间统一按 Asia/Shanghai 展示，与服务端解释口径一致，不依赖设备时区。
public enum ActivityTime {
    public static let zone = TimeZone(identifier: "Asia/Shanghai")!
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    public static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    public static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        return formatter.string(from: date)
    }

    /// 「11月2日 周日 14:00–16:00」；跨天时两端都带日期。
    public static func range(_ start: String, _ end: String) -> String {
        guard let s = parse(start), let e = parse(end) else { return "" }
        let day = formatter("M月d日 EEE")
        let time = formatter("HH:mm")
        if calendar.isDate(s, inSameDayAs: e) {
            return "\(day.string(from: s)) \(time.string(from: s))–\(time.string(from: e))"
        }
        return "\(day.string(from: s)) \(time.string(from: s)) – \(day.string(from: e)) \(time.string(from: e))"
    }

    public static func short(_ raw: String) -> String {
        guard let date = parse(raw) else { return "" }
        return formatter("M月d日 HH:mm").string(from: date)
    }

    public static func day(_ raw: String, now: Date = Date()) -> String {
        guard let date = parse(raw) else { return "日期待确认" }
        let thisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return formatter(thisYear ? "M月d日 EEE" : "yyyy年M月d日 EEE").string(from: date)
    }

    public static func hours(_ start: String, _ end: String) -> String {
        guard let first = parse(start), let last = parse(end) else { return "时间待确认" }
        let time = formatter("HH:mm")
        let until = calendar.isDate(first, inSameDayAs: last) ? time.string(from: last) : short(end)
        return "\(time.string(from: first))–\(until)"
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }
}

/// 活动列表分页：一次只有一条在途请求，切换列表或刷新会作废旧响应，按 ID 去重。
@Observable
@MainActor
public final class ActivityListStore {
    public typealias PageLoader = (String, String?) async throws -> ActivityPage
    public typealias FilteredLoader = (String, String?, ActivityFilters) async throws -> ActivityPage

    public private(set) var tab: String
    public private(set) var filters = ActivityFilters()
    public private(set) var items: [ActivityView] = []
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public private(set) var errorMessage: String?

    private var cursor: String?
    private var cursors = Set<String>()
    private var depth = 0
    private var generation = 0
    private let loadPage: FilteredLoader

    public convenience init(tab: String = "recommend", loadPage: @escaping PageLoader) {
        self.init(tab:tab,fetch:{ tab, cursor, _ in try await loadPage(tab,cursor) })
    }

    public init(tab: String = "recommend", fetch: @escaping FilteredLoader = { tab, cursor, filters in
        if tab == "organized" { return try await APIClient.shared.organizedActivities(cursor:cursor,q:filters.text) }
        if tab == "upcoming" || tab == "history" {
            return try await APIClient.shared.myActivities(state:tab,cursor:cursor,q:filters.text)
        }
        return try await APIClient.shared.activities(tab:tab,cursor:cursor,q:filters.text,category:filters.category)
    }) {
        self.tab = tab
        self.loadPage = fetch
    }

    /// Invalidate old rows before the keyboard debounce starts. Never display
    /// or paginate a previous query under the newly typed text.
    public func select(tab requested: String, filters requestedFilters: ActivityFilters) {
        let scoped = requestedFilters.scoped(to:requested)
        guard requested != tab || filters != scoped else { return }
        clear()
        tab = requested
        filters = scoped
    }

    public func refresh(tab requested: String? = nil, filters requestFilters: ActivityFilters? = nil,
                        restoring: Bool = false) async {
        select(tab:requested ?? tab,filters:requestFilters ?? filters)
        guard !Task.isCancelled else { return }
        guard filters.problem == nil else { errorMessage = filters.problem; return }
        generation += 1
        let current = generation
        let goal = restoring ? max(1, depth) : 1
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        defer { if generation == current { isLoading = false } }
        do {
            var next: String?
            var visited = Set<String>(), rows = [ActivityView]()
            var loaded = 0
            repeat {
                let page = try await loadPage(tab, next, filters)
                guard generation == current, !Task.isCancelled else { return }
                next = try continuation(page,visited:&visited)
                rows.append(contentsOf:page.items)
                loaded += 1
            } while loaded < goal && next != nil
            items = unique(rows)
            cursor = next
            cursors = visited
            depth = loaded
            hasMore = next != nil
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            failed(error)
        }
    }

    public func loadMore() async {
        guard !Task.isCancelled, !isLoading, !isLoadingMore, hasMore, let cursor else { return }
        let current = generation
        isLoadingMore = true
        errorMessage = nil
        defer { if generation == current { isLoadingMore = false } }
        do {
            let page = try await loadPage(tab, cursor, filters)
            guard generation == current, !Task.isCancelled else { return }
            var visited = cursors
            self.cursor = try continuation(page,visited:&visited)
            items = unique(items + page.items)
            cursors = visited
            depth += 1
            hasMore = self.cursor != nil
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            failed(error)
        }
    }

    /// 详情页报名或取消后用服务端结果替换列表里的同一项。
    public func replace(_ activity: ActivityView) {
        guard let index = items.firstIndex(where: { $0.id == activity.id }) else { return }
        if let version = items[index].version, (activity.version ?? -1) < version { return }
        guard items[index] != activity else { return }
        // A registration can change without advancing the event's edit
        // version. A page requested before the receipt must never undo it.
        generation += 1
        isLoading = false
        isLoadingMore = false
        if tab == "upcoming" || tab == "history" {
            let history = ["CANCELLED","ENDED"].contains(activity.phase)
            if !(activity.isRegistered || activity.isWaitlisted || activity.isPending) || history != (tab == "history") {
                items.remove(at:index)
                return
            }
        }
        items[index] = activity
    }

    public func clear() {
        generation += 1
        filters = ActivityFilters()
        depth = 0
        cursors.removeAll()
        items = []
        cursor = nil
        hasMore = false
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
    }

    private func failed(_ error: Error) {
        var sensitive = filters.isFiltering || !["recommend", "week"].contains(tab) ||
            items.contains { $0.canManage || $0.teamPowers?.isEmpty == false }
        if let api = error as? APIError {
            switch api {
            case .unauthorized: sensitive = true
            case .server(_, _, let status) where [401, 403, 404].contains(status): sensitive = true
            default: break
            }
        }
        if sensitive {
            let current = filters
            clear()
            filters = current
        }
        errorMessage = (error as? LocalizedError)?.errorDescription ?? "活动加载失败，请重试"
    }

    private func continuation(_ page: ActivityPage, visited: inout Set<String>) throws -> String? {
        if !page.hasMore { return nil }
        guard let token = page.nextCursor, !token.isEmpty, visited.insert(token).inserted else {
            hasMore = false
            cursor = nil
            throw ToolIssue("活动列表已变化，请刷新后再试。")
        }
        return token
    }

    private func unique(_ input: [ActivityView]) -> [ActivityView] {
        var seen = Set<Int64>()
        return input.filter { seen.insert($0.id).inserted }
    }
}
