import Foundation

public struct PathwayWatch: Decodable, Equatable {
    public let unread: Bool
    public let lastNoticeAt: String?
}

/// Aggregates only. This endpoint deliberately provides no list of followers.
public struct PathwayDemand: Decodable, Identifiable {
    public let topic, scope: String
    public let minimum: Int
    public var id: String { topic + ":" + scope }
    public var scopeTitle: String {
        scope == "MAJOR" ? "本专业" : scope == "COLLEGE" ? "本学院" : "本校"
    }
}

public extension PathwayMap {
    func watched(at now: Date = Date()) -> [PathwayTopic] {
        topics.filter { $0.watch != nil }.sorted {
            let a = $0.hasUpdate(at: now)
            let b = $1.hasUpdate(at: now)
            if a != b { return a }
            let left = $0.watch?.lastNoticeAt.flatMap(BulletinDraft.parse) ?? .distantPast
            let right = $1.watch?.lastNoticeAt.flatMap(BulletinDraft.parse) ?? .distantPast
            return left == right ? $0.id < $1.id : left > right
        }
    }
}

public extension PathwayTopic {
    internal static let schoolChecks: Set<String> = ["teacher", "mandarin", "cet4", "cet6", "ncre", "industry"]
    var needsLocalCheck: Bool {
        Self.schoolChecks.contains(id)
    }
    func hasUpdate(at now: Date = Date()) -> Bool {
        watch?.unread == true && rule?.usable(at: now) == true
    }
    var bulletinQuery: String {
        switch id {
        case "cet4": return "四级"
        case "cet6": return "六级"
        case "mandarin": return "普通话"
        case "teacher": return "教师资格"
        case "ncre": return "计算机等级"
        case "grad": return "考研"
        case "recommend": return "推免"
        case "internship": return "实习"
        default: return guideName
        }
    }
}

public extension APIClient {
    func watchPathway(_ topic: PathwayTopic, enabled: Bool) async throws -> PathwayMap {
        var body: [String: Any] = ["enabled": enabled]
        body["ruleId"] = topic.rule?.id
        return try await request(path:"pathways/\(topic.id)/watch", method:"PUT", body:body)
    }
    func readPathwayUpdate(_ topic: PathwayTopic, ruleID: Int64) async throws -> PathwayMap {
        try await request(path:"pathways/\(topic.id)/watch/read", method:"POST", body:["ruleId":ruleID])
    }
    func pathwayDemand() async throws -> [PathwayDemand] {
        try await request(path:"admin/pathways/demand")
    }
}
