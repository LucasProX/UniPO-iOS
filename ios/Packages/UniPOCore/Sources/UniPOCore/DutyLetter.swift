import Foundation

/// A private explanation of a freshly verified appointment. This is never an
/// authorization source for the workbench or for performing an action.
public struct DutyLetter: Identifiable, Equatable, Sendable {
    public struct Stamp: Codable, Hashable, Sendable {
        let id: Int64
        let appointment: Int64?
        let position: Int64?
        let role: String
        let scope: String
        let start: Date?
        let end: Date?
        let rights: [String]
    }
    public let id: Stamp
    public let organization: String
    public let position: String
    public let responsibilities: [String]
    public var expiration: Date? { id.end }
    public var delegated: Bool { id.appointment != nil }
    public var notice: String {
        if delegated { return "这份分工只适用于本组织的活动。新增职责需你再次确认。" }
        if id.role == "LETTER_REVIEWER" { return "请保护投稿人的隐私。来信和审核记录只在审核区内处理。" }
        if id.role == "STUDENT_UNION" { return "核实时请回避本人的申请，妥善保管同学提交的材料。" }
        return "请在任职范围内使用这些权限，妥善保管同学的个人信息。"
    }

    // An account may hold several grants in the same scope. Restrict each
    // explanation to that role's subset of the live capability list.
    private static let descriptions = [
        "post.official": "发布带官方标识的内容", "post.feature": "置顶帖子",
        "post.moderate": "下架或恢复帖子", "post.validity": "核实攻略有效期",
        "activity.publish": "发布活动", "activity.manage": "管理范围内的活动",
        "activity.manage_own": "管理本人发起的活动", "guide.manage": "维护成长任务与攻略的关联",
        "report.handle": "受理并处理举报", "student.verify": "核实社团、院学生会及专业联络人申请",
        "letter.review": "领取来信，审阅、退回或转交复核",
        "school.words": "维护并发布本校词库"
    ]
    private static func template(_ role: String) -> (scope: String, codes: [String])? {
        let own = ["activity.publish", "activity.manage_own"]
        let events = ["post.official", "activity.publish", "activity.manage"]
        let review = ["post.moderate", "report.handle"]
        let guides = ["post.validity", "guide.manage"]
        switch role {
        case "CLUB_LEAD": return ("SCHOOL", own)
        case "STUDENT_UNION": return ("SCHOOL", own + ["student.verify"])
        case "COLLEGE_UNION": return ("COLLEGE", own)
        case "MAJOR_REP": return ("MAJOR", own)
        case "LETTER_REVIEWER": return ("SCHOOL", ["letter.review"])
        case "MENTOR": return ("MAJOR", ["guide.manage"])
        case "SCHOOL_EDITOR": return ("SCHOOL", guides)
        case "SCHOOL_AUTHORITY": return ("SCHOOL", events + guides)
        case "MODERATOR": return ("SCHOOL", review + ["letter.review"])
        case "COLLEGE_OPERATOR": return ("COLLEGE", events + review)
        case "MAJOR_OPERATOR": return ("MAJOR", events)
        case "SCHOOL_OPERATOR": return ("SCHOOL", events + guides + review + ["post.feature", "student.verify", "letter.review"])
        case "CONTENT_EDITOR": return ("PLATFORM", ["post.official"] + guides)
        default: return nil
        }
    }

    public static func issued(to holder: UserProfile, access: Capabilities,
                              appointments: [TeamAppointment] = [], at now: Date = Date()) -> [Self] {
        guard holder.id > 0, let school = holder.schoolId, school > 0,
              StudentPlate.visibleUID(holder.publicUid) else { return [] }
        let teams = (access.teams ?? []).filter { $0.schoolId == school && $0.active(at: now) }
        var result = [Self]()
        for grant in access.grants ?? [] {
            guard grant.id > 0, grant.current(at: now), grant.revokedAt == nil,
                  grant.userUid == nil || grant.userUid == holder.publicUid,
                  let role = template(grant.role), role.scope == grant.scopeType,
                  !grant.roleLabel.isEmpty else { continue }
            let start = grant.startsAt.flatMap { ActivityTime.parse($0) }
            if grant.startsAt != nil && (start == nil || (start ?? .distantFuture) > now) { continue }
            let end = grant.expiresAt.flatMap { ActivityTime.parse($0) }
            if CommunityRole(rawValue: grant.role) != nil && end == nil { continue }
            let scope: String
            if role.scope == "PLATFORM" {
                guard grant.scopeId == nil else { continue }
                scope = "PLATFORM"
            } else {
                let expected = role.scope == "SCHOOL" ? school : role.scope == "COLLEGE" ? holder.collegeId : holder.majorId
                guard let area = grant.scopeId, area > 0, area == expected else { continue }
                scope = "\(role.scope):\(area)"
            }
            var codes = role.codes.filter { code in
                access.capabilities.contains {
                    $0.capability == code && ($0.scopes.contains(scope) ||
                        access.platformRole == "ADMIN" && $0.scopes.contains("PLATFORM"))
                }
            }
            // This policy is narrower than a platform administrator or general
            // moderation grant. The server rechecks it when reading and saving.
            if !codes.isEmpty, role.scope == "SCHOOL",
               ["SCHOOL_OPERATOR","SCHOOL_AUTHORITY","STUDENT_UNION"].contains(grant.role) {
                codes.append("school.words")
            }
            let names = codes.compactMap { descriptions[$0] }
            guard !names.isEmpty else { continue }
            let team = teams.first {
                $0.leader && $0.id == grant.id && $0.role == grant.role && $0.scopeId == grant.scopeId &&
                    ActivityTime.parse($0.expiresAt) == end
            }
            let stamp = Stamp(id: grant.id, appointment: nil, position: nil, role: grant.role,
                              scope: scope, start: start, end: end, rights: codes.sorted())
            result.append(Self(id: stamp, organization: team?.name ?? grant.scopeName ?? "",
                               position: grant.roleLabel, responsibilities: names))
        }
        for team in teams where !team.leader {
            // A pending expansion of duties must not advertise unaccepted
            // powers. Match the *seat*, not the display name of the position.
            let matches = appointments.filter {
                $0.teamId == team.id && $0.active && $0.uid == holder.publicUid && $0.title == team.position &&
                    $0.id > 0 && $0.positionId > 0 && !$0.title.isEmpty
            }
            guard matches.count == 1, let seat = matches.first,
                  let start = ActivityTime.parse(seat.createdAt), start <= now,
                  let end = ActivityTime.parse(seat.expiresAt), end > now,
                  let until = ActivityTime.parse(team.expiresAt) else { continue }
            let powers = StudentPower.values(team.powers).filter {
                seat.powers.contains($0.rawValue) && seat.offered.contains($0.rawValue)
            }
            guard !powers.isEmpty else { continue }
            let stamp = Stamp(id: team.id, appointment: seat.id, position: seat.positionId, role: team.role,
                              scope: "\(team.scopeType):\(team.scopeId)", start: start, end: min(end, until),
                              rights: powers.map(\.rawValue).sorted())
            result.append(Self(id: stamp, organization: team.name, position: team.position,
                               responsibilities: powers.map(\.label)))
        }
        return result
    }

    // Store only immutable appointment keys and acknowledged rights. The
    // private notebook isolates them by server, account and school.
    @MainActor public static func read(in space: PrivateNotebook.Space, using notes: PrivateNotebook? = nil) throws -> Set<Stamp> {
        let book = notes ?? .shared
        guard let key = try book.ids(space: space, shelf: .dutyLetters).first,
              let row = try book.read([Stamp].self, space: space, shelf: .dutyLetters, id: key) else { return [] }
        return Set(row.value)
    }

    @MainActor public func acknowledge(in space: PrivateNotebook.Space, using notes: PrivateNotebook? = nil) throws {
        let book = notes ?? .shared
        let previous = try book.ids(space: space, shelf: .dutyLetters).first.flatMap {
            try book.read([Stamp].self, space: space, shelf: .dutyLetters, id: $0)
        }
        let stamps = [id] + Array((previous?.value ?? []).filter { $0 != id }.prefix(199))
        _ = try book.save(stamps, space: space, shelf: .dutyLetters, previous: previous)
    }
}
