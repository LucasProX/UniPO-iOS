import Foundation
import Observation

public enum ActivityCategory: String, CaseIterable, Identifiable, Sendable {
    case lecture = "LECTURE", competition = "COMPETITION", volunteer = "VOLUNTEER"
    case sports = "SPORTS", culture = "CULTURE", group = "CLASS", other = "OTHER"

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .lecture: return "讲座"
        case .competition: return "比赛"
        case .volunteer: return "志愿"
        case .sports: return "体育"
        case .culture: return "文艺"
        case .group: return "班级"
        case .other: return "其他"
        }
    }
}

/// Search is transient. The same normalized value drives request identity,
/// pagination and the wire request. Roster text is never used in URLs.
public struct ActivityFilters: Hashable, CustomStringConvertible, CustomDebugStringConvertible, Sendable {
    public let text: String
    public let category: ActivityCategory?
    public init(_ text: String = "", category: ActivityCategory? = nil) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = category
    }
    public var description: String { "ActivityFilters(private)" }
    public var debugDescription: String { description }
    public var isFiltering: Bool { !text.isEmpty || category != nil }
    public var problem: String? {
        if text.unicodeScalars.count > 80 { return "关键词最多 80 个字。" }
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "请去掉关键词里的换行或控制字符。" }
        return nil
    }
    func checkedText() throws -> String? {
        if let problem { throw ToolIssue(problem) }
        return text.isEmpty ? nil : text
    }
    public static func supportsCategory(_ tab: String) -> Bool { tab == "recommend" || tab == "week" }
    public func scoped(to tab: String) -> Self {
        Self.supportsCategory(tab) ? self : Self(text)
    }
}

public enum ActivityTextLimits {
    public static func problem(title: String, location: String, description: String, notice: String,
                               organizer: String = "") -> String? {
        for (label, value, maximum) in [("标题",title,80), ("地点",location,120), ("主办方",organizer,80),
                                        ("活动介绍",description,5000), ("报名须知",notice,1000)] {
            if value.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > maximum {
                return "\(label)不能超过 \(maximum) 字。"
            }
        }
        return nil
    }
}

/// 保持服务端顺序与游标不变。精选有独立日期，第一条普通活动仍要带日期标题。
public struct ActivityLine: Identifiable {
    public var id: Int64 { event.id }
    public let event: ActivityView
    public let featured: Bool
    public let beginsDay: Bool

    public static func rows(_ events: [ActivityView], featureFirst: Bool) -> [Self] {
        var previous: String?
        return events.enumerated().map { index, event in
            let featured = featureFirst && index == 0
            let key = dayKey(event.startsAt)
            let begins = !featured && previous != key
            if !featured { previous = key }
            return Self(event: event, featured: featured, beginsDay: begins)
        }
    }

    private static func dayKey(_ raw: String) -> String {
        if raw.hasSuffix("+08:00") { return String(raw.prefix(10)) }
        if let date = ActivityTime.parse(raw) { return String(ActivityTime.iso(date).prefix(10)) }
        return ""
    }
}

public extension ActivityView {
    var seatsLabel: String {
        guard let capacity else { return "不限名额" }
        let remaining = max(0, capacity - registeredCount)
        return remaining == 0 ? "名额已满" : "剩 \(remaining) 席"
    }

    var signupLabel: String {
        if phase == "CANCELLED" { return "已取消" }
        if checkinRevoked { return "签到已撤销" }
        if checkedIn { return "已签到" }
        if isDisqualified { return "资格已取消" }
        if isRejected { return "未通过" }
        if phase == "ENDED" { return "已结束" }
        if isPending { return "待审核" }
        if isRegistered { return checkinOpen ? "可签到" : "已报名" }
        if isWaitlisted { return myWaitlistPosition.map { "候补第 \($0) 位" } ?? "候补中" }
        if phase == "OPEN" {
            if requireApproval { return "需审核" }
            if isFull { return waitlistEnabled ? "可候补" : "名额已满" }
        }
        return phaseLabel
    }

    var canWithdraw: Bool {
        (isPending || isRegistered || isWaitlisted) && !checkedIn && !checkinRevoked &&
            ["OPEN", "CLOSED"].contains(phase)
    }

    var withdrawalLabel: String {
        if isPending { return "撤回申请" }
        return isWaitlisted ? "退出候补" : "取消报名"
    }
}

public struct ActivityEditImpact: Equatable {
    public struct Change: Equatable, Identifiable {
        public var id: String { title }
        public let title: String
        public let before: String
        public let after: String
    }
    public let changes: [Change]
    public let notifiesParticipants: Bool
    public let promotions: Int

    public init(from original: ActivityView, to draft: UpdateActivityInput, replacingCover: Bool = false) {
        let baseline = UpdateActivityInput(activity: original)
        var rows = [Change]()
        func compare(_ name: String, _ before: String, _ after: String) {
            let clean = after.trimmingCharacters(in: .whitespacesAndNewlines)
            if before != clean {
                rows.append(Change(title: name, before: before.isEmpty ? "未填写" : before,
                                   after: clean.isEmpty ? "已移除" : clean))
            }
        }
        func range(_ value: UpdateActivityInput) -> String {
            ActivityTime.range(ActivityTime.iso(value.startsAt), ActivityTime.iso(value.endsAt))
        }
        compare("活动时间", range(baseline), range(draft))
        compare("地点", baseline.location, draft.location)
        notifiesParticipants = !rows.isEmpty
        compare("报名截止", ActivityTime.short(original.signupDeadline), ActivityTime.short(ActivityTime.iso(draft.signupDeadline)))
        compare("名额", baseline.capacity.map { "\($0) 人" } ?? "不限", draft.capacity.map { "\($0) 人" } ?? "不限")
        promotions = draft.capacity == original.capacity ? 0 :
            min(original.waitlistCount, max(0, (draft.capacity ?? Int.max) - original.registeredCount))
        compare("标题", baseline.title, draft.title)
        compare("介绍", baseline.description, draft.description)
        compare("报名须知", baseline.notice, draft.notice)
        if replacingCover || draft.coverUrl != nil {
            rows.append(Change(title: "封面", before: original.coverUrl?.isEmpty == false ? "原封面" : "无封面",
                               after: replacingCover || draft.coverUrl?.isEmpty == false ? "新封面" : "已移除"))
        }
        changes = rows
    }
}

/// 选择、移除和恢复均只在设备上操作。上传成功后保留地址，业务请求重试不重复上传。
@MainActor @Observable
public final class ActivityCoverDraft {
    public typealias Upload = (Data) async throws -> String
    public let original: String?
    public private(set) var jpeg: Data?
    public private(set) var removing = false
    public private(set) var uploading = false
    public private(set) var preparing = false
    public var changed: Bool { removing || jpeg != nil || uploaded != nil }
    public var displayedURL: String? { removing || jpeg != nil ? nil : (uploaded ?? original) }
    public private(set) var uploaded: String?
    @ObservationIgnored private var transfer: Task<String, Error>?

    public init(original: String? = nil) {
        let value = original?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.original = value?.isEmpty == false ? value : nil
    }

    public convenience init(copy: ActivityDraft) {
        self.init()
        jpeg = copy.jpeg
        uploaded = copy.media?.path
    }

    public func preparing(_ busy: Bool) { preparing = busy }

    public func replace(with data: Data) {
        guard !uploading, !data.isEmpty else { return }
        jpeg = data
        uploaded = nil
        removing = false
    }

    public func remove() {
        guard !uploading else { return }
        jpeg = nil
        uploaded = nil
        removing = original != nil
    }

    public func restore() {
        guard !uploading else { return }
        remove()
        removing = false
    }

    public func cancelUpload() { transfer?.cancel() }

    public func resolve(upload: @escaping Upload = { bytes in
        try await APIClient.shared.uploadImage(data: bytes, filename: "activity.jpg", purpose: "activity").url
    }) async throws -> String? {
        guard !uploading, !preparing, !Task.isCancelled else { throw CancellationError() }
        if removing { return "" }
        if let uploaded { return uploaded }
        guard let jpeg else { return nil }
        uploading = true
        let job = Task { try await upload(jpeg) }
        transfer = job
        defer { transfer = nil; uploading = false }
        let url = try await withTaskCancellationHandler {
            do { return try await job.value }
            catch {
                if job.isCancelled { throw CancellationError() }
                throw error
            }
        } onCancel: {
            job.cancel()
        }
        guard !job.isCancelled, !Task.isCancelled else { throw CancellationError() }
        guard url.utf16.count <= 500, AppConfig.absoluteURL(url) != nil else { throw APIError.invalidURL }
        uploaded = url
        return url
    }
}
