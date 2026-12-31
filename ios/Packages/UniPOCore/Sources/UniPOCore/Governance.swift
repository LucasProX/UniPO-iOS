import Foundation

public enum CommunityRole: String, CaseIterable, Identifiable, Sendable {
    case club = "CLUB_LEAD"
    case council = "STUDENT_UNION"
    case collegeCouncil = "COLLEGE_UNION"
    case representative = "MAJOR_REP"
    case letter = "LETTER_REVIEWER"
    case editor = "SCHOOL_EDITOR"
    case mentor = "MENTOR"
    case school = "SCHOOL_AUTHORITY"
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .club: return "社团会长"
        case .council: return "校学生会负责人"
        case .collegeCouncil: return "院学生会负责人"
        case .representative: return "专业联络人"
        case .letter: return "表白墙审核员"
        case .editor: return "校园编辑"
        case .mentor: return "专业导师"
        case .school: return "校方代表"
        }
    }

    public var rights: String {
        switch self {
        case .club: return "在本校发起活动，管理自己发起的场次，不能设置成长奖励。"
        case .council: return "独立核验本校的社团会长、院学生会和专业联络人，也可组织本人负责的校内活动。"
        case .collegeCouncil: return "面向本院或本院专业发布活动，处理本人发起场次的报名与签到。"
        case .representative: return "为本专业组织交流活动，管理自己发布的场次。"
        case .letter: return "在独立信箱领取本校来信，审阅、退回或转交复核。不能管理举报和其他校园内容。"
        case .editor: return "核实校园攻略的有效期，维护本校任务与攻略的关联。"
        case .mentor: return "仅维护当前专业的任务与攻略关联，不获得校方发布或审核权限。"
        case .school: return "须有机构正式授权。可发布校方通知，管理本校活动与攻略。"
        }
    }
}

public struct IdentityRequest: Decodable, Identifiable, Sendable {
    public let id: Int64
    public let role: String
    public let roleLabel: String
    public let organization: String
    public let scope: String
    public let statement: String
    public let applicantUid: String?
    public let status: String
    public let decision: String?
    public let method: String?
    public let reference: String?
    public let expiresAt: String?
    public let createdAt: String

    public var statusText: String {
        switch status {
        case "APPROVED": return "已授权"
        case "REJECTED": return "未通过"
        case "REVOKED": return "已撤销"
        case "EXPIRED": return "已到期"
        case "CANCELLED": return "已取消"
        default: return "待核实"
        }
    }
}

public struct AppealRecord: Decodable, Identifiable, Sendable {
    public let caseId: Int64
    public var id: Int64 { caseId }
    public let targetType: String
    public let excerpt: String?
    public let status: String
    public let statement: String?
    public let decision: String?
    public let removedAt: String?
    public let submittedAt: String?
    public let reviewedAt: String?

    public var statusText: String {
        switch status {
        case "ELIGIBLE": return "可以申诉"
        case "RESTORED": return "已恢复"
        case "UPHELD": return "维持原处理"
        default: return "待独立复核"
        }
    }
}

public struct GovernancePage<Item: Decodable & Sendable>: Decodable, Sendable {
    public let items: [Item]
    public let nextCursor: String?
    public let canReview: Bool
}

public extension APIClient {
    func governanceApplications(mode: String, cursor: String?) async throws -> GovernancePage<IdentityRequest> {
        var query = [URLQueryItem(name: "mode", value: mode)]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "governance/applications", query: query)
    }

    func applyForRole(_ role: CommunityRole, organization: String, statement: String, expectedSchoolId: Int64,
                      expectedRevision: UInt64? = nil) async throws -> IdentityRequest {
        try await createInSchool("governance/applications",
                                 body:["role":role.rawValue,"organization":organization,"statement":statement],
                                 expectedSchoolId:expectedSchoolId,expectedRevision:expectedRevision)
    }

    func decideIdentity(_ id: Int64, action: String, reason: String, method: String? = nil,
                        reference: String? = nil, expiresAt: String? = nil) async throws -> IdentityRequest {
        var body = ["action": action, "reason": reason]
        if action == "APPROVE" {
            body["method"] = method
            body["reference"] = reference
            body["expiresAt"] = expiresAt
        }
        return try await request(path: "governance/applications/\(id)/decide", method: "POST", body: body)
    }

    func governanceAppeals(queue: Bool, cursor: String?) async throws -> GovernancePage<AppealRecord> {
        var query = [URLQueryItem(name: "queue", value: queue ? "true" : "false")]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "governance/appeals", query: query)
    }

    func submitAppeal(caseID: Int64, statement: String) async throws -> AppealRecord {
        try await request(path: "governance/appeals/\(caseID)", method: "POST", body: ["statement": statement])
    }

    func decideAppeal(caseID: Int64, restore: Bool, reason: String) async throws -> AppealRecord {
        try await request(path: "governance/appeals/\(caseID)/decide", method: "POST",
                          body: ["action": restore ? "RESTORE" : "UPHOLD", "reason": reason])
    }
}
