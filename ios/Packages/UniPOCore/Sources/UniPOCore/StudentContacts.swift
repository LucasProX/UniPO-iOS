import Foundation

public enum ContactLane: String, CaseIterable, Identifiable, Sendable {
    case friends, following, followers
    public var id:String { rawValue }
    public var title:String {
        switch self {
        case .friends: return "互关"
        case .following: return "我关注的"
        case .followers: return "关注我的"
        }
    }
}

public struct StudentContact: Decodable, Identifiable, Hashable, Sendable {
    public let id:Int64
    public let uid,nickname:String
    public let major,grade,avatarUrl:String?
    public let following,followedBy:Bool
    public let card:StudentPlate
    public var relationship: FollowRelationship {
        FollowRelationship(following:following,followedBy:followedBy)
    }
    public var subtitle:String {
        if let seal=card.seal(),card.uid==uid { return seal.organization }
        let parts=[major,grade].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "ID "+uid : parts.joined(separator:" · ")
    }
    public static func query(_ raw:String,cursor:String?) throws -> [String:String] {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.utf16.count<=40 else { throw APIError.invalidURL }
        var body=["text":text]
        if let cursor {
            guard let value=Int64(cursor),value>0,String(value)==cursor else { throw APIError.invalidURL }
            body["cursor"]=cursor
        }
        return body
    }
}

public extension APIClient {
    func contacts(_ lane:ContactLane, text:String="", cursor:String?=nil) async throws -> CommunityPage<StudentContact> {
        let body=try StudentContact.query(text,cursor:cursor)
        return try await request(path:"social/contacts/"+lane.rawValue,method:"POST",body:body)
    }

    func removeFollower(uid:String) async throws {
        let allowed=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_"))
        guard !uid.isEmpty,uid.unicodeScalars.allSatisfy(allowed.contains) else { throw APIError.invalidURL }
        let _:Bool=try await request(path:"users/me/followers/"+uid,method:"DELETE")
    }

    func newFollowerCount() async throws -> Int {
        struct Response: Decodable { let count:Int }
        let value:Response=try await request(path:"users/me/followers/new-count")
        return max(0,value.count)
    }

    func markFollowersSeen() async throws {
        let _:Bool=try await request(path:"users/me/followers/seen",method:"POST")
    }
}
