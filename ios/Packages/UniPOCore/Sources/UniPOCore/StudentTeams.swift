import Foundation

/// A duty is tied to the verified term, not to a reusable organization name.
/// Wire values stay strings so newer roles can be read without authorizing unknown operations.
public enum StudentPower: String, CaseIterable, Hashable, Sendable {
    case publish = "PUBLISH", roster = "ROSTER", review = "REVIEW"
    case disqualify = "DISQUALIFY", checkin = "CHECKIN"

    public var label: String {
        switch self {
        case .publish: return "发布活动"
        case .roster: return "查看报名名单"
        case .review: return "审核报名"
        case .disqualify: return "取消报名资格"
        case .checkin: return "出示签到码"
        }
    }
    public var detail: String {
        switch self {
        case .publish: return "主办方锁定为本组织，不含奖励权限"
        case .roster: return "关闭时会同时移除报名审核与取消资格权限"
        case .review: return "通过或拒绝待审核的报名"
        case .disqualify: return "活动开始前可移除未签到者，须说明原因"
        case .checkin: return "仅展示动态码，不能代签或撤销签到"
        }
    }
    public static func values(_ codes: [String]) -> [StudentPower] {
        allCases.filter { codes.contains($0.rawValue) }
    }
    public static func describe(_ codes: [String]) -> String {
        values(codes).map(\.label).joined(separator: "、")
    }
    public static func selecting(_ item: StudentPower, on: Bool, in current: Set<StudentPower>) -> Set<StudentPower> {
        var result = current
        if on {
            result.insert(item)
            if item == .review || item == .disqualify { result.insert(.roster) }
        } else {
            result.remove(item)
            if item == .roster { result.subtract([.review,.disqualify]) }
        }
        return result
    }
}

public struct StudentDuty: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let role: String
    public let scopeType: String
    public let scopeId: Int64
    public let schoolId: Int64
    public let position: String
    public let leader: Bool
    public let powers: [String]
    public let expiresAt: String
    public let needsAcceptance: Bool

    public func active(at time: Date = Date()) -> Bool {
        guard id > 0, scopeId > 0, schoolId > 0, let date = ActivityTime.parse(expiresAt),
              date > time, !StudentPower.values(powers).isEmpty else { return false }
        switch role {
        case "CLUB_LEAD","STUDENT_UNION": return scopeType == "SCHOOL" && scopeId == schoolId
        case "COLLEGE_UNION": return scopeType == "COLLEGE"
        case "MAJOR_REP": return scopeType == "MAJOR"
        default: return false
        }
    }
    public func allows(_ power: StudentPower, at time: Date = Date()) -> Bool {
        active(at: time) && powers.contains(power.rawValue)
    }
    public var organization: StudentOrganization {
        StudentOrganization(id:id, name:name, role:role, scope:nil, expiresAt:expiresAt)
    }
}

public struct StudentOrganization: Codable, Identifiable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let role: String
    public let scope: String?
    public let expiresAt: String?
    public init(id: Int64, name: String, role: String = "", scope: String? = nil, expiresAt: String? = nil) {
        self.id = id; self.name = name; self.role = role; self.scope = scope; self.expiresAt = expiresAt
    }
    public var kind: String {
        switch role {
        case "STUDENT_UNION": return "校学生会"
        case "COLLEGE_UNION": return "院学生会"
        case "MAJOR_REP": return "专业组织"
        case "CLUB_LEAD": return "学生社团"
        default: return "学生组织"
        }
    }
}

public struct TeamPosition: Codable, Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let powers: [String]
    public let version: Int
    public let members: Int
    public let invited: Int
    public var vacant: Bool { members == 0 && invited == 0 }
}

public struct TeamAppointment: Codable, Identifiable, Hashable, Sendable {
    public let id: Int64
    public let teamId: Int64
    public let teamName: String
    public let positionId: Int64
    public let title: String
    public let uid: String
    public let nickname: String
    public let avatarUrl: String?
    public let leaderName: String
    public let state: String
    public let offered: [String]
    public let powers: [String]
    public let reason: String
    public let createdAt: String
    public let expiresAt: String
    public let version: Int
    public let positionVersion: Int
    public let needsAcceptance: Bool
    public var active: Bool { state == "ACTIVE" }
    public var additions: [String] { offered.filter { !powers.contains($0) } }
    public var canConfirm: Bool {
        needsAcceptance && !offered.isEmpty && offered.allSatisfy { StudentPower(rawValue:$0) != nil }
    }
    public enum Decision: String, Sendable {
        case accept = "ACCEPT", decline = "DECLINE", leave = "LEAVE", revoke = "REVOKE"
    }
    public func permits(_ decision: Decision, viewer: String?, managing: Bool, at time: Date = Date()) -> Bool {
        guard let viewer, !viewer.isEmpty, !uid.isEmpty, state == "INVITED" || active,
              let end = ActivityTime.parse(expiresAt), end > time else { return false }
        if managing { return decision == .revoke && viewer != uid }
        guard viewer == uid else { return false }
        switch decision {
        case .accept: return canConfirm
        case .decline: return !active
        case .leave: return active
        case .revoke: return false
        }
    }
    func command(_ decision: Decision, reason: String?) -> [String: Any] {
        var body: [String:Any] = ["action":decision.rawValue, "version":version, "positionVersion":positionVersion]
        if decision == .revoke { body["reason"] = reason?.trimmingCharacters(in:.whitespacesAndNewlines) }
        return body
    }
}

public extension Capabilities {
    /// School selection may change without logging out. Keep independently
    /// authorized duties and filter only the student organization memberships.
    func withCurrentTeams(atSchool school: Int64?, at time: Date = Date()) -> Self {
        var copy = self
        copy.teams = teams?.filter { $0.schoolId == school && $0.active(at:time) }
        return copy
    }

    var nextTeamExpiry: Date? {
        teams?.compactMap { ActivityTime.parse($0.expiresAt) }.min()
    }
}

public struct TeamPage<Item: Codable>: Codable {
    public let items: [Item]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int
}

public struct TeamChange: Codable {
    public let id: Int64
    public let state: String
}

public extension APIClient {
    private func teamCursor(_ cursor: String?) -> [URLQueryItem] {
        var query = [URLQueryItem(name:"limit", value:"20")]
        if let cursor { query.append(URLQueryItem(name:"cursor", value:cursor)) }
        return query
    }

    func studentOrganizations(cursor: String? = nil) async throws -> TeamPage<StudentOrganization> {
        try await request(path:"governance/teams", query:teamCursor(cursor))
    }
    func teamAppointments(team: Int64? = nil, cursor: String? = nil) async throws -> TeamPage<TeamAppointment> {
        let path = team.map { "governance/teams/\($0)/members" } ?? "governance/teams/appointments"
        return try await request(path:path, query:teamCursor(cursor))
    }
    func teamPositions(team: Int64, cursor: String? = nil) async throws -> TeamPage<TeamPosition> {
        try await request(path:"governance/teams/\(team)/positions", query:teamCursor(cursor))
    }
    func teamActivities(team: Int64, managing: Bool, cursor: String? = nil, q: String = "") async throws -> ActivityPage {
        var query = teamCursor(cursor)
        if managing {
            query.append(URLQueryItem(name:"teamId", value:String(team)))
            if let keyword = try ActivityFilters(q).checkedText() {
                query.append(URLQueryItem(name:"q",value:keyword))
            }
        }
        let path = managing ? "activities/organized" : "activities/team/\(team)"
        let result: ActivityPage = try await request(path:path, query:query)
        guard result.items.allSatisfy({ $0.teamId == team }) else { throw URLError(.cannotParseResponse) }
        return result
    }
    func teamOrganizerProfile(_ id: Int64) async throws -> ActivityOrganizerProfile {
        try await request(path:"activities/organizer-profile", query:[URLQueryItem(name:"teamId",value:String(id))])
    }
    @discardableResult func savePosition(team: Int64, previous: TeamPosition?, title: String,
                                          powers: Set<StudentPower>) async throws -> TeamChange {
        var path = "governance/teams/\(team)/positions"
        var payload: [String:Any] = ["title":title.trimmingCharacters(in:.whitespacesAndNewlines),
                                      "powers":StudentPower.allCases.filter { powers.contains($0) }.map(\.rawValue)]
        if let previous {
            path += "/\(previous.id)"
            payload["action"] = "EDIT"
            payload["version"] = previous.version
        }
        return try await request(path:path, method:"POST", body:payload)
    }
    @discardableResult func archivePosition(team: Int64, position: TeamPosition) async throws -> TeamChange {
        try await request(path:"governance/teams/\(team)/positions/\(position.id)", method:"POST",
                          body:["action":"ARCHIVE","version":position.version])
    }
    @discardableResult func inviteToPosition(team: Int64, position: TeamPosition, uid: String,
                                              until: Date, reason: String) async throws -> TeamChange {
        try await request(path:"governance/teams/\(team)/invite", method:"POST",
                          body:["positionId":position.id,"positionVersion":position.version,
                                "userUid":uid.trimmingCharacters(in:.whitespacesAndNewlines),
                                "reason":reason.trimmingCharacters(in:.whitespacesAndNewlines),
                                "expiresAt":ActivityTime.iso(until)])
    }
    @discardableResult func decideAppointment(_ seat: TeamAppointment, decision: TeamAppointment.Decision,
                                              reason: String? = nil) async throws -> TeamChange {
        try await request(path:"governance/teams/appointments/\(seat.id)", method:"POST",
                          body:seat.command(decision,reason:reason))
    }

    @discardableResult func revokeEligibility(activityID: Int64, registrationID: Int64,
                                              version: Int, reason: String) async throws -> ActivityRosterEntry {
        try await request(path:"activities/\(activityID)/registrations/\(registrationID)/disqualify",
                          method:"POST", body:["reason":reason.trimmingCharacters(in:.whitespacesAndNewlines),
                                               "eligibilityVersion":version])
    }
}
