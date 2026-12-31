import Foundation

/// A cross-circle bookmark contains only a preview. The linked detail is always re-authorized.
public struct CircleSave: Identifiable, Hashable, Decodable {
    public enum Kind: String, CaseIterable, Codable {
        case discussion = "TOPIC", file = "FILE"
    }
    public let id, circleId: Int64
    public let circleName, title, summary, savedAt: String
    public let thumbnail, fileName: String?
    public let sizeBytes: Int
    public let kind: Kind

    public var link: CampusLink? {
        guard circleId > 0, id > 0 else { return nil }
        return kind == .discussion ? .discussion(circleId, id) : .resource(circleId, id)
    }

    public func belongs(to shelf:Kind) -> Bool {
        guard shelf == kind, link != nil, !circleName.isEmpty else { return false }
        return kind == .discussion || (fileName?.isEmpty == false && sizeBytes >= 0)
    }

    var removalPath: String? {
        guard belongs(to:kind) else { return nil }
        let folder = kind == .discussion ? "topics" : "resources"
        return "circles/\(circleId)/\(folder)/\(id)/favorite"
    }
}

public extension APIClient {
    func circleSaves(_ kind:CircleSave.Kind, cursor:String?=nil) async throws -> CommunityPage<CircleSave> {
        let page:CommunityPage<CircleSave> = try await request(path:"circles/saved",
            query:parameters(["kind":kind.rawValue,"limit":"20"],cursor:cursor))
        guard page.items.allSatisfy({ $0.belongs(to:kind) }) else { throw URLError(.cannotParseResponse) }
        return page
    }

    func removeCircleSave(_ entry:CircleSave) async throws {
        guard let path=entry.removalPath else { throw URLError(.badURL) }
        let query=parameters(["enabled":"false"])
        switch entry.kind {
        case .discussion:
            let topic:ChannelTopic = try await request(path:path,method:"PUT",query:query)
            guard topic.id==entry.id,topic.circleId==entry.circleId,topic.favorite==false
            else { throw URLError(.cannotParseResponse) }
        case .file:
            let file:ChannelFile = try await request(path:path,method:"PUT",query:query)
            guard file.id==entry.id,file.circleId==entry.circleId,file.favorite==false
            else { throw URLError(.cannotParseResponse) }
        }
    }
}
