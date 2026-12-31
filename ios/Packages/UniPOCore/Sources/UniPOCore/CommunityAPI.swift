import Foundation

extension APIClient {
    func parameters(_ values: [String: String?], cursor: String? = nil) -> [URLQueryItem] {
        var items = values.keys.sorted().compactMap { name -> URLQueryItem? in
            guard let value = values[name] ?? nil, !value.isEmpty else { return nil }
            return .init(name: name, value: value)
        }
        if let cursor, !cursor.isEmpty { items.append(.init(name: "cursor", value: cursor)) }
        return items
    }

    public func letters(box: LetterBox = .recent, stamp: LetterStamp? = nil,
                        cursor: String? = nil) async throws -> CommunityPage<PostView> {
        try await request(path: "posts/letters",
                          query: parameters(["mode": box.rawValue, "mood": stamp?.rawValue], cursor: cursor))
    }

    public func wallPosts(mode: String = "open", kind: String? = nil, category: String? = nil,
                          cursor: String? = nil) async throws -> CommunityPage<PostView> {
        try await request(path: "wall", query: parameters(["mode": mode, "kind": kind, "category": category], cursor: cursor))
    }

    public func topicPreferences() async throws -> TopicPreferences {
        try await request(path: "wall/topics")
    }

    public func preferTopic(_ tag: String, choice: String) async throws -> TopicPreferences {
        try await request(path: "wall/topics", method: "PUT", body: ["tag": tag, "preference": choice])
    }

    public func wallTeam(_ id: Int64) async throws -> WallTeam {
        try await request(path: "wall/\(id)/team")
    }

    public func joinWallTeam(_ id: Int64, joined: Bool) async throws -> WallTeam {
        try await request(path: "wall/\(id)/team", method: "PUT", query: parameters(["joined": String(joined)]))
    }

    public func decideWall(_ id: Int64, action: String, version: Int, commentID: Int64? = nil) async throws -> WallCard {
        var body: [String: Any] = ["action": action, "version": version]
        if let commentID { body["commentId"] = commentID }
        return try await request(path: "wall/\(id)", method: "PUT", body: body)
    }

    public func marketItems(mode: String = "all", sellerID: Int64? = nil, status: String? = nil,
                            category: String? = nil, condition: String? = nil, maxCents: Int? = nil,
                            sort: String = "new", text: String = "", cursor: String? = nil) async throws -> CommunityPage<MarketItem> {
        let filters: [String: String?] = [
            "mode": mode, "sellerId": sellerID.map(String.init), "status": status,
            "category": category, "condition": condition, "maxCents": maxCents.map(String.init),
            "sort": sort, "q": text
        ]
        return try await request(path: "market/items", query: parameters(filters, cursor: cursor))
    }

    public func marketItem(_ id: Int64) async throws -> MarketItem {
        try await request(path: "market/items/\(id)")
    }

    public func exchangeSummary() async throws -> ExchangeSummary {
        try await request(path: "market/summary")
    }

    public func saveMarketItem(_ item: MarketItem?, title: String, description: String, category: String,
                               condition: String, priceCents: Int, originalPriceCents: Int?, handover: String,
                               location: String, images: [Int64], requestKey: String,
                               expectedSchoolId: Int64? = nil, expectedRevision: UInt64? = nil) async throws -> MarketItem {
        var body: [String: Any] = [
            "title": title, "description": description, "category": category, "condition": condition,
            "priceCents": priceCents, "handover": handover, "location": location, "imageIds": images
        ]
        if let originalPriceCents { body["originalPriceCents"] = originalPriceCents }
        if let item {
            body["version"] = item.version
            return try await request(path: "market/items/\(item.id)", method: "PUT", body: body,
                                     expectedRevision: expectedRevision)
        }
        return try await createInSchool("market/items",body:body,expectedSchoolId:expectedSchoolId,
                                        expectedRevision:expectedRevision,headers:["Idempotency-Key":requestKey])
    }

    public func favoriteMarketItem(_ id: Int64, enabled: Bool) async throws -> MarketItem {
        try await request(path: "market/items/\(id)/favorite", method: "PUT",
                          query: parameters(["enabled": String(enabled)]))
    }

    public func changeSale(_ item: MarketItem, to status: String) async throws -> MarketItem {
        try await request(path: "market/items/\(item.id)/status", method: "PUT",
                          body: ["version": item.version, "status": status])
    }

    public func deleteMarketItem(_ id: Int64, version: Int) async throws {
        guard id > 0, version > 0 else { throw APIError.invalidURL }
        let removed: Bool = try await request(path: "market/items/\(id)", method: "DELETE",
                                              query: parameters(["version": String(version)]))
        guard removed else { throw URLError(.cannotParseResponse) }
    }

    public func marketMeetings(_ mode: String = "all", itemID: Int64? = nil,
                               cursor: String? = nil) async throws -> CommunityPage<MarketMeeting> {
        try await request(path: "market/meetings",
                          query: parameters(["mode": mode, "itemId": itemID.map(String.init)], cursor: cursor))
    }

    public func requestMeeting(_ item: MarketItem, when: Date, place: String, cents: Int) async throws -> MarketMeeting {
        try await request(path: "market/items/\(item.id)/meetings", method: "POST", body: [
            "meetAt": ISO8601DateFormatter().string(from: when), "place": place, "offerCents": cents,
            "listingVersion": item.version
        ])
    }

    public func changeMeeting(_ meeting: MarketMeeting, action: String) async throws -> MarketMeeting {
        try await request(path: "market/meetings/\(meeting.id)", method: "PUT",
                          query: parameters(["action": action, "revision": String(meeting.revision)]))
    }

    public func reviseMeeting(_ meeting: MarketMeeting, when: Date, place: String, cents: Int) async throws -> MarketMeeting {
        try await request(path: "market/meetings/\(meeting.id)/proposal", method: "PUT", body: [
            "meetAt": ISO8601DateFormatter().string(from: when), "place": place, "offerCents": cents,
            "revision": meeting.revision
        ])
    }

    public func thankPeer(_ meeting: MarketMeeting, tag: String) async throws -> MarketMeeting {
        try await request(path: "market/meetings/\(meeting.id)/thanks", method: "PUT", body: ["tag": tag])
    }

    public func campusCircles(_ mode: String = "all", text: String = "", category: String? = nil,
                              cursor: String? = nil, sort: CircleOrder = .standard) async throws -> CommunityPage<CampusCircle> {
        try await request(path: "circles", query: parameters(["mode": mode, "q": text, "category": category,
                                                           "sort": sort.rawValue, "limit": "20"], cursor: cursor))
    }

    public func campusCircle(_ id: Int64) async throws -> CampusCircle {
        try await request(path: "circles/\(id)")
    }

    public func saveCircle(_ circle: CampusCircle?, name: String, category: String, description: String,
                           announcement: String, staffFiles: Bool = false,
                           coverMediaId:Int64? = nil,clearCover:Bool = false,expectedSchoolId: Int64? = nil,
                           expectedRevision: UInt64? = nil) async throws -> CampusCircle {
        var body: [String: Any] = ["name": name, "category": category, "description": description,
                                   "announcement": announcement, "uploadManagersOnly": staffFiles]
        let cover = try CircleCover.fields(original:circle,media:coverMediaId,clear:clearCover)
        body.merge(cover) { _,value in value }
        if let circle {
            body["version"] = circle.version
            return try await request(path: "circles/\(circle.id)", method: "PUT", body: body,expectedRevision:expectedRevision)
        }
        return try await createInSchool("circles",body:body,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:expectedRevision)
    }

    public func closeCircle(_ id: Int64) async throws {
        _ = try await request(path: "circles/\(id)", method: "DELETE") as Bool
    }

    public func joinCircle(_ id: Int64, joined: Bool) async throws -> CampusCircle {
        try await request(path: "circles/\(id)/membership", method: "PUT", query: parameters(["joined": String(joined)]))
    }

    public func circleMembers(_ id: Int64, cursor: String? = nil) async throws -> CommunityPage<ChannelMember> {
        try await request(path: "circles/\(id)/members", query: parameters([:], cursor: cursor))
    }

    public func manageMember(_ circle: Int64, user: Int64, transfer: Bool) async throws -> CampusCircle {
        try await request(path: "circles/\(circle)/\(transfer ? "owner" : "members")/\(user)",
                          method: transfer ? "PUT" : "DELETE")
    }

    public func moderator(_ circle: Int64, user: Int64, enabled: Bool) async throws -> ChannelMember {
        try await request(path: "circles/\(circle)/members/\(user)/moderator", method: "PUT",
                          query: parameters(["enabled": String(enabled)]))
    }

    public func sections(_ circle: Int64) async throws -> [ChannelSection] {
        try await request(path: "circles/\(circle)/sections")
    }

    public func saveSection(_ circle: Int64, section: ChannelSection?, name: String, description: String,
                            restricted: Bool) async throws -> ChannelSection {
        var body: [String: Any] = ["name": name, "description": description, "announcementsOnly": restricted]
        let path = "circles/\(circle)/sections"
        if let section {
            body["version"] = section.version
            return try await request(path: path + "/\(section.id)", method: "PUT", body: body)
        }
        return try await request(path: path, method: "POST", body: body)
    }

    public func deleteSection(_ section: ChannelSection) async throws {
        _ = try await request(path: "circles/\(section.circleId)/sections/\(section.id)", method: "DELETE",
                              query: parameters(["version": String(section.version)])) as Bool
    }

    public func channelTopics(_ id: Int64, parent: Int64? = nil, section: Int64? = nil,
                              mode: String = "all", search: String = "",
                              cursor: String? = nil, layer: String? = nil, rootReply: Int64? = nil) async throws -> CommunityPage<ChannelTopic> {
        try await request(path: "circles/\(id)/topics",
                          query: parameters(["parentId": parent.map(String.init), "sectionId": section.map(String.init),
                                             "mode": mode, "q": search, "layer": layer, "limit": "20",
                                             "rootReplyId": rootReply.map(String.init)], cursor: cursor))
    }

    public func channelTopic(_ circle: Int64, id: Int64) async throws -> ChannelTopic {
        try await request(path: "circles/\(circle)/topics/\(id)")
    }

    public func postTopic(_ circle: Int64, parent: Int64? = nil, title: String, content: String,
                          section: Int64? = nil, file: Int64? = nil, images: [Int64] = [],
                          key: String = UUID().uuidString, labels: [String]? = nil, replyTo: Int64? = nil) async throws -> ChannelTopic {
        var fields: [String: Any] = ["title": title, "content": content, "imageIds": images]
        if parent == nil, let section, section > 0 { fields["sectionId"] = section }
        if let file { fields["fileId"] = file }
        if let labels { fields["labels"] = labels }
        if let replyTo { fields["replyToId"] = replyTo }
        return try await request(path: "circles/\(circle)/topics", method: "POST",
                                 query: parameters(["parentId": parent.map(String.init)]),
                                 body: fields, headers: ["Idempotency-Key": key])
    }

    public enum TopicControl: String { case lock, like, favorite, pin }

    public func setTopic(_ topic: ChannelTopic, _ control: TopicControl, enabled: Bool) async throws -> ChannelTopic {
        try await request(path: "circles/\(topic.circleId)/topics/\(topic.id)/\(control.rawValue)",
                          method: "PUT", query: parameters(["enabled": String(enabled)]))
    }

    public func pinTopic(_ topic: ChannelTopic, enabled: Bool) async throws -> ChannelTopic {
        try await request(path: "circles/\(topic.circleId)/topics/\(topic.id)/pin", method: "PUT",
                          query: parameters(["enabled": String(enabled)]))
    }

    public func deleteTopic(_ topic: ChannelTopic) async throws {
        _ = try await request(path: "circles/\(topic.circleId)/topics/\(topic.id)", method: "DELETE") as Bool
    }

    public func channelResources(_ id: Int64, search: String = "", mode: String = "all",
                                 format: String = "all", cursor: String? = nil) async throws -> CommunityPage<ChannelFile> {
        let page: CommunityPage<ChannelFile> = try await request(path:"circles/\(id)/resources",
                  query:parameters(["q":search,"mode":mode,"format":format,"limit":"20"],cursor:cursor))
        guard page.items.allSatisfy({ $0.id > 0 && $0.circleId == id && (mode != "saved" || $0.favorite == true) })
        else { throw URLError(.cannotParseResponse) }
        return page
    }

    public func favoriteResource(_ resource: ChannelFile, enabled: Bool) async throws -> ChannelFile {
        try await request(path: "circles/\(resource.circleId)/resources/\(resource.id)/favorite", method: "PUT",
                          query: parameters(["enabled": String(enabled)]))
    }

    public func deleteResource(_ resource: ChannelFile) async throws {
        _ = try await request(path: "circles/\(resource.circleId)/resources/\(resource.id)", method: "DELETE") as Bool
    }

    public func reportCommunity(_ kind: CommunityObject, id: Int64, reason: String) async throws -> CommunityFlag {
        try await request(path: "community/flags/\(kind.rawValue)/\(id)", method: "POST", body: ["reason": reason])
    }

    public func communityFlags(mine: Bool = true, cursor: String? = nil) async throws -> CommunityPage<CommunityFlag> {
        try await request(path: "community/flags", query: parameters(["mine": String(mine)], cursor: cursor))
    }

    public func actionsOnMyContent(cursor: String? = nil) async throws -> CommunityPage<CommunityAction> {
        try await request(path: "community/flags/actions", query: parameters([:], cursor: cursor))
    }

    public func communityReceipt(_ id: Int64) async throws -> CommunityReceipt {
        try await request(path: "community/flags/\(id)/receipt")
    }

    public func appealCommunityAction(_ id: Int64, statement: String) async throws -> CommunityAction {
        try await request(path: "community/flags/\(id)/appeal", method: "POST", body: ["statement": statement])
    }

    public func appealsForReview(cursor: String? = nil) async throws -> CommunityPage<CommunityFlag> {
        try await request(path: "community/flags/appeals", query: parameters([:], cursor: cursor))
    }

    public func reviewCommunityAppeal(_ id: Int64, restore: Bool, reason: String) async throws -> CommunityFlag {
        try await request(path: "community/flags/\(id)/appeal", method: "PUT", body: ["restore": restore, "reason": reason])
    }

    public func communityEvidence(_ id: Int64) async throws -> CommunityEvidence {
        try await request(path: "community/flags/\(id)")
    }

    public func decideCommunityFlag(_ id: Int64, remove: Bool, reason: String) async throws -> CommunityFlag {
        try await request(path: "community/flags/\(id)", method: "PUT", body: ["remove": remove, "reason": reason])
    }
}
