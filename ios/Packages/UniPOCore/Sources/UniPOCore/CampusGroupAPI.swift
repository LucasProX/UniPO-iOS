import Foundation

/// Enrollment, group ownership and moderation are scoped to the authenticated campus.
/// All writes use the latest version the user reviewed. A stale confirmation is never retried as a new decision.
extension APIClient {
    public func campusGroups(mode: String = "mine", text: String = "", cursor: String? = nil) async throws -> CommunityPage<CampusRoom> {
        try await request(path: "groups", query: parameters(["mode":mode,"q":text],cursor:cursor))
    }
    public func groupCounter() async throws -> GroupCounter {
        try await request(path: "groups/unread")
    }
    public func groupDetail(_ id: Int64) async throws -> RoomDetail {
        try await request(path: "groups/\(id)")
    }
    public func saveGroup(_ existing: CampusRoom?, title: String, about: String, theme: RoomTheme, listed: Bool,
                          quiet: Bool, requestKey: String, avatarMediaID: Int64? = nil, clearAvatar: Bool = false,
                          expectedSchoolId: Int64? = nil, expectedRevision: UInt64? = nil) async throws -> RoomDetail {
        guard (avatarMediaID ?? 1) > 0, !(clearAvatar && (avatarMediaID != nil || existing == nil)) else {
            throw URLError(.badURL)
        }
        var body: [String:Any] = ["title":title,"about":about,"theme":theme.rawValue,"entryMode":listed ? "APPROVAL" : "INVITE"]
        if let avatarMediaID { body["avatarMediaId"] = avatarMediaID }
        if let existing {
            if clearAvatar { body["clearAvatar"] = true }
            body["version"] = existing.version
            body["muteAll"] = quiet
            return try await request(path: "groups/\(existing.id)", method: "PUT", body: body,expectedRevision:expectedRevision)
        }
        body["clientKey"] = requestKey
        return try await createInSchool("groups",body:body,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:expectedRevision)
    }
    public func groupNotice(_ room: CampusRoom, content: String) async throws -> RoomDetail {
        try await request(path: "groups/\(room.id)/announcement", method:"PUT", body:["version":room.version,"content":content])
    }
    public func groupPin(_ room: CampusRoom, messageID: Int64?) async throws -> RoomDetail {
        var body: [String:Any] = ["version":room.version]
        if let messageID { body["messageId"] = messageID }
        return try await request(path: "groups/\(room.id)/pin", method:"PUT",body:body)
    }
    public func groupSeen(_ id: Int64, through: Int64? = nil, notice: Int? = nil) async throws {
        var body: [String:Any] = [:]
        if let through { body["through"] = through }
        if let notice { body["noticeVersion"] = notice }
        _ = try await request(path: "groups/\(id)/read",method:"PUT",body:body) as Bool
    }
    public func groupSettings(_ room: CampusRoom, alias: String, favorite: Bool, quiet: Bool) async throws -> RoomDetail {
        try await request(path: "groups/\(room.id)/preferences", method: "PUT",
                          body:["alias":alias,"version":room.membershipVersion,"favorite":favorite,"quiet":quiet])
    }
    public func groupMembership(_ room: CampusRoom, action: String, reason: String = "") async throws {
        var body: [String:Any] = ["action":action]
        if action == "APPLY" { body["note"] = reason }
        else if ["CLOSE","CANCEL_TRANSFER","TAKE","PASS"].contains(action) { body["version"] = room.version }
        else { body["version"] = room.membershipVersion }
        _ = try await request(path:"groups/\(room.id)/membership",method:"POST",body:body) as Bool
    }
    public func roomMembers(_ id: Int64, mode: String = "active", text: String = "", cursor: String? = nil) async throws -> CommunityPage<RoomPerson> {
        try await request(path: "groups/\(id)/members", query: parameters(["mode":mode,"q":text],cursor:cursor))
    }
    public func roomCandidates(_ id: Int64, text: String = "", cursor: String? = nil) async throws -> CommunityPage<RoomCandidate> {
        var body = ["text":text]
        if let cursor { body["cursor"] = cursor }
        return try await request(path:"groups/\(id)/candidates",method:"POST",body:body)
    }
    public func groupInvite(_ id: Int64, uid: String) async throws {
        _ = try await request(path:"groups/\(id)/members",method:"POST",body:["action":"INVITE","uid":uid]) as Bool
    }
    public func groupManage(_ id: Int64, person: RoomPerson, decision: String, minutes: Int? = nil) async throws {
        var body: [String:Any] = ["action":decision,"uid":person.uid,"version":person.version]
        if let minutes { body["minutes"] = minutes }
        _ = try await request(path:"groups/\(id)/members",method:"POST",body:body) as Bool
    }
    public func roomLines(_ id: Int64, kind: String = "ALL", cursor: String? = nil) async throws -> CommunityPage<RoomLine> {
        try await request(path:"groups/\(id)/messages",query:parameters(["kind":kind],cursor:cursor))
    }
    public func roomLine(_ id: Int64, message: Int64) async throws -> RoomLine {
        try await request(path:"groups/\(id)/messages/\(message)")
    }
    public func roomWindow(_ id: Int64, message: Int64) async throws -> RoomWindow {
        let result: RoomWindow = try await request(path:"groups/\(id)/messages/\(message)/context")
        return try result.checked(group:id,message:message)
    }
    public func roomSearch(_ id: Int64, kind: String, text: String, cursor: String? = nil) async throws -> CommunityPage<RoomLine> {
        var body = ["text":text,"kind":kind]
        if let cursor { body["cursor"] = cursor }
        return try await request(path:"groups/\(id)/search", method:"POST",body:body)
    }
    public func groupSend(_ id: Int64, text: String, clientKey: String, mention: String? = nil,
                          reply: Int64? = nil, file: RoomFile? = nil, expectedRevision: UInt64? = nil) async throws -> RoomLine {
        let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard clean.utf16.count <= 1800, !clean.isEmpty || file != nil else {
            throw APIError.server(code:"GROUP",message:"每条消息最多 1,800 字",status:400)
        }
        var values = ["content":clean,"clientKey":clientKey]
        if let mention { values["mentionUid"] = mention }
        if let file {
            if let reply { values["replyTo"] = String(reply) }
            return try await multipart(path:"groups/\(id)/attachments",fields:values,query:[],
                                       filename:file.name,type:file.type,data:file.data,expectedRevision:expectedRevision)
        }
        var body: [String:Any] = values
        if let reply { body["replyTo"] = reply }
        return try await request(path:"groups/\(id)/messages",method:"POST",body:body,expectedRevision:expectedRevision)
    }
    public func roomFileData(_ line: RoomLine) async throws -> Data {
        guard line.attachment, let mime = line.contentType else { throw URLError(.unsupportedURL) }
        let url = AppConfig.apiBaseURL.appendingPathComponent(line.path + "/download")
        let data = try await protectedBytes(url,limit:RoomFile.limit,type:mime)
        guard data.count == line.sizeBytes else { throw URLError(.cannotDecodeContentData) }
        return data
    }
    public func groupReact(_ message: RoomLine, emoji: String) async throws -> RoomLine {
        try await request(path:message.path + "/reaction",method:"PUT", body:["emoji":message.mineEmoji == emoji ? "" : emoji])
    }
    public func groupErase(_ message: RoomLine) async throws {
        _ = try await request(path:message.path,method:"DELETE") as Bool
    }
    public func groupReport(_ message: RoomLine, reason: String) async throws {
        _ = try await request(path:message.path + "/report",method:"POST",body:["reason":reason]) as Bool
    }
    public func groupTickets(_ id: Int64, cursor: String? = nil) async throws -> CommunityPage<RoomTicket> {
        try await request(path:"groups/\(id)/reports",query:parameters([:],cursor:cursor))
    }
    public func groupResolve(_ id: Int64, ticket: Int64, remove: Bool) async throws {
        _ = try await request(path:"groups/\(id)/reports/\(ticket)",method:"PUT",
                              body:["action":remove ? "REMOVE" : "KEEP"]) as Bool
    }
}
