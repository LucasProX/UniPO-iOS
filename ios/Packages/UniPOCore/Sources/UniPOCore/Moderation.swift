import Foundation

/// 当前用户能做什么、在哪些范围（`GET /users/me/capabilities`）。客户端只据此决定显示哪些运营入口。
public struct Capabilities: Codable, Hashable {
    public struct Scope: Codable, Hashable {
        public let capability: String
        public let scopes: [String]
    }

    public struct Assignment: Codable, Hashable, Identifiable, Sendable {
        public let id: Int64
        public let role: String
        public let roleLabel: String
        public let scopeName: String?
        public let scopeId: Int64?
        public let expiresAt: String?
        public let active: Bool
        // The permissions endpoint also returns the holder, scope and effective
        // interval. Older personal-campus snapshots may omit these fields.
        public var userUid: String? = nil
        public var scopeType: String? = nil
        public var startsAt: String? = nil
        public var revokedAt: String? = nil

        public func current(at now: Date) -> Bool {
            guard active else { return false }
            guard let expiresAt else { return true }
            guard let end = ActivityTime.parse(expiresAt) else { return false }
            return end > now
        }
    }

    public var grants: [Assignment]? = nil
    public var teams: [StudentDuty]? = nil
    public var positionInvites: Int? = nil
    public var currentTeams: [StudentDuty] { (teams ?? []).filter { $0.active() } }
    public let platformRole: String
    public let capabilities: [Scope]

    public func has(_ capability: String) -> Bool {
        capabilities.contains { $0.capability == capability && !$0.scopes.isEmpty }
    }

    /// 能处理举报、审核待发布的帖子。
    public var canHandleReports: Bool { has("report.handle") }

    public var hasDesk: Bool { platformRole == "ADMIN" || !currentTeams.isEmpty || capabilities.contains { !$0.scopes.isEmpty } }

    public var deskTitle: String {
        if platformRole == "ADMIN" { return "平台管理员" }
        let roles = (grants ?? []).filter { $0.current(at: Date()) }.map(\.roleLabel)
        if !roles.isEmpty { return roles.joined(separator:" · ") }
        let positions = currentTeams.map(\.position)
        return positions.isEmpty ? "校园成员" : positions.joined(separator:" · ")
    }

    public func canReviewCommunity(school: Int64?) -> Bool { atSchool("report.handle", school) }
    public func atSchool(_ code: String, _ school: Int64?) -> Bool {
        guard let school else { return false }
        if platformRole == "ADMIN" { return true }
        return capabilities.contains { item in
            item.capability == code && (item.scopes.contains("PLATFORM") || item.scopes.contains("SCHOOL:\(school)"))
        }
    }
}

public enum ReportSeverity: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case red = "RED", orange = "ORANGE", blue = "BLUE", gray = "GRAY"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .red: return "紧急"
        case .orange: return "优先"
        case .blue: return "常规"
        case .gray: return "其他"
        }
    }
    public static func highest(_ categories: [String]) -> Self {
        let levels = Set(categories.map { category -> Self in
            switch category {
            case "privacy","harmful","porn": return .red
            case "fraud","harassment","impersonation": return .orange
            case "outsider","spam": return .blue
            case "filter:letter": return .gray
            default: return category.hasPrefix("filter:") ? .orange : .gray
            }
        })
        return allCases.first(where: levels.contains) ?? .gray
    }
}

/// 举报处理单（O01）。version 用于领取、处置时的并发校验。
public struct ReportCase: Codable, Identifiable, Hashable {
    public struct CategoryCount: Codable, Hashable {
        public let category: String
        public let label: String
        public let count: Int
    }

    public let id: Int64
    public let targetType: String
    public let targetId: Int64
    public let targetStatus: String?
    public let targetUserUid: String?
    public let targetUserNickname: String?
    public let status: String
    public let reportCount: Int
    public let categories: [CategoryCount]
    public let snapshot: String?
    public let firstReportedAt: String?
    public let lastReportedAt: String?
    public let assigneeUid: String?
    public let assigneeNickname: String?
    public let claimedAt: String?
    public let resolution: String?
    public let resolutionNote: String?
    public let handledAt: String?
    public let version: Int
    public var severity: String? = nil
    public var priority: ReportSeverity {
        severity.flatMap(ReportSeverity.init(rawValue:)) ?? .highest(categories.map(\.category))
    }

    public var isOpen: Bool { status == "PENDING" || status == "IN_PROGRESS" }

    public var targetLabel: String {
        switch targetType {
        case "POST": return targetStatus == "pending" ? "待审核 PO" : "PO"
        case "COMMENT": return "评论"
        default: return "用户"
        }
    }

    /// 只有系统识别、没有用户举报的单。
    public var isSystemOnly: Bool { categories.allSatisfy { $0.category.hasPrefix("filter:") } }

    public var isPendingPost: Bool { targetType == "POST" && targetStatus == "pending" }

    /// Old servers could return an entire private submission in this string.
    /// Only an ordinary report against a currently published PO may use the excerpt.
    public var reviewExcerpt: String? {
        if targetType != "POST" { return snapshot }
        guard targetStatus == "published", !categories.isEmpty,
              !categories.contains(where: { $0.category.hasPrefix("filter:") }) else { return nil }
        return snapshot
    }

    public var statusLabel: String {
        switch status {
        case "PENDING": return "待领取"
        case "IN_PROGRESS": return "处理中"
        case "RESOLVED": return "已处理"
        default: return "已驳回"
        }
    }

    public var resolutionLabel: String? {
        switch resolution {
        case "REMOVED": return targetType == "COMMENT" ? "已隐藏评论" : "已隐藏"
        case "DELETED": return "已删除"
        case "APPROVED": return "已通过审核"
        case "NO_VIOLATION": return "未违规"
        case "HANDLED": return "已用其他方式处理"
        default: return nil
        }
    }

    /// 对象此刻的状态（帖子 / 评论 / 用户），帮审核员判断是否已被别处处理。
    public var targetStatusLabel: String? {
        switch targetStatus {
        case "published", "visible", "active": return "正常显示"
        case "pending": return "待审核"
        case "removed": return "已下架"
        case "hidden": return "已隐藏"
        case "deleted": return "已删除"
        case "disabled": return "已封禁"
        default: return nil
        }
    }

    public var categorySummary: String {
        categories.map { $0.count > 1 ? "\($0.label) ×\($0.count)" : $0.label }.joined(separator: "、")
    }
}

public struct ReportCasePage: Codable, Hashable {
    public let items: [ReportCase]
    public let nextBeforeId: Int64?
}

public struct ReportCaseDetail: Codable, Hashable {
    public struct Report: Codable, Identifiable, Hashable {
        public let id: Int64
        public let source: String
        public let category: String
        public let categoryLabel: String
        public let detail: String?
        public let reporterUid: String?
        public let createdAt: String?
        public var evidenceIds: [Int64]? = nil

        public var isSystem: Bool { source == "FILTER" }
    }

    public let kase: ReportCase
    public let reports: [Report]
    public var post: PostView? = nil

    public func reviewPost(viewer: String?) -> PostView? {
        guard let post, let status = post.status, kase.targetType == "POST", kase.targetId == post.id,
              kase.targetStatus == status, ["published","pending","removed"].contains(status) else { return nil }
        if status == "pending" {
            let unassigned = kase.status == "PENDING" && kase.assigneeUid == nil
            let claimed = kase.status == "IN_PROGRESS" && viewer != nil && kase.assigneeUid == viewer
            guard unassigned || claimed else { return nil }
        }
        if post.anonymous == true {
            guard status != "removed", post.author.uid == "00000000", post.author.id == 0,
                  post.author.avatarUrl == nil else { return nil }
        }
        return post
    }
}

/// 处置方式，与服务端 `ResolveRequest.action` 一致。
public enum CaseAction: String, CaseIterable, Identifiable {
    case removeContent = "REMOVE_CONTENT"
    case hideContent = "HIDE_CONTENT"
    case deleteContent = "DELETE_CONTENT"
    case approveContent = "APPROVE_CONTENT"
    case noViolation = "NO_VIOLATION"
    case handled = "HANDLED"

    public var id: String { rawValue }

    public func title(for kase: ReportCase) -> String {
        switch self {
        case .removeContent: return kase.targetType == "COMMENT" ? "隐藏评论" : "下架"
        case .hideContent: return kase.targetType == "COMMENT" ? "隐藏评论" : "隐藏 PO"
        case .deleteContent: return "删除 PO"
        case .approveContent: return "通过审核"
        case .noViolation: return "未违规"
        case .handled: return "已用其他方式处理"
        }
    }

    /// 这张单可以选哪些处置。
    public static func available(for kase: ReportCase) -> [CaseAction] {
        var actions: [CaseAction] = []
        if kase.isPendingPost { actions.append(.approveContent) }
        if kase.targetType != "USER", kase.targetStatus != "deleted" {
            if kase.severity == nil { actions.append(.removeContent) }
            else {
                if kase.targetStatus != "removed", kase.targetStatus != "hidden" { actions.append(.hideContent) }
                if kase.targetType == "POST", ["published","pending","removed"].contains(kase.targetStatus ?? "") {
                    actions.append(.deleteContent)
                }
            }
        }
        if !kase.isPendingPost {
            actions.append(.noViolation)
            actions.append(.handled)
        }
        return actions
    }
}
