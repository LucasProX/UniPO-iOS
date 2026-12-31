import Foundation

public enum RoomRole: String, Decodable, Sendable {
    case owner = "OWNER", admin = "ADMIN", member = "MEMBER", invited = "INVITED", applied = "APPLIED", none = "NONE"
    public var staff: Bool { self == .owner || self == .admin }
    public var active: Bool { staff || self == .member }
    public var label: String {
        switch self {
        case .owner: return "群主"
        case .admin: return "管理员"
        case .member: return "群成员"
        case .invited: return "受邀"
        case .applied: return "申请中"
        case .none: return "未加入"
        }
    }
    public func mayManage(_ other: RoomRole, sameUser: Bool) -> Bool {
        staff && !sameUser && other != .owner && (self == .owner || other != .admin)
    }
}

public enum RoomTheme: String, Decodable, CaseIterable, Identifiable, Sendable {
    case sky = "SKY", wave = "WAVE", club = "CLUB", study = "STUDY", sport = "SPORT"
    case music = "MUSIC", cat = "CAT", camera = "CAMERA"
    public var id: String { rawValue }
    public var art: String { "room_" + rawValue.lowercased() }
    public var title: String {
        switch self {
        case .sky: return "纸飞机"
        case .wave: return "海浪"
        case .club: return "小花"
        case .study: return "课本"
        case .sport: return "篮球"
        case .music: return "音符"
        case .cat: return "橘猫"
        case .camera: return "相机"
        }
    }
}
public struct RoomCandidate: Identifiable, Decodable, Hashable, Sendable {
    public let id: Int64
    public let uid, nickname: String
    public let avatarUrl: String?
    public let state: String
    public var canInvite: Bool { state == "READY" }
    public var actionTitle: String {
        switch state {
        case "ACTIVE": return "已加入"
        case "INVITED": return "已邀请"
        case "APPLIED": return "审核申请"
        case "READY": return "邀请"
        default: return "暂不可邀"
        }
    }
    public var afterInvitation: Self {
        RoomCandidate(id:id, uid:uid, nickname:nickname, avatarUrl:avatarUrl, state:"INVITED")
    }
}

public struct RoomPerson: Identifiable, Decodable, Hashable, Sendable {
    public let id: Int64
    public let uid, nickname: String
    public let avatarUrl, alias: String?
    public let role: RoomRole
    public let mutedUntil, joinedAt, note: String?
    public let acknowledged: Bool
    public let version: Int
    public let card: StudentPlate?
    public let canRetract: Bool?
    public var name: String {
        guard let alias, !alias.isEmpty else { return nickname }
        return alias
    }
    public var muted: Bool {
        guard let mutedUntil, let end = ActivityTime.parse(mutedUntil) else { return false }
        return end > Date()
    }
}
public struct RoomNotice: Decodable, Hashable, Sendable {
    public let content, author, publishedAt: String
    public let version: Int
    public let acknowledged: Bool
    public let acknowledgedCount: Int
}
public struct RoomQuote: Decodable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let author, summary: String
}
public struct RoomEmoji: Decodable, Hashable, Identifiable, Sendable {
    public static let choices = ["LIKE","HEART","THANKS","LAUGH","YES","WOW"]
    public static func glyph(_ key: String) -> String {
        ["LIKE":"👍","HEART":"❤️","THANKS":"🙏","LAUGH":"😄","YES":"👌","WOW":"😮"][key] ?? "•"
    }
    public let emoji: String
    public let count: Int
    public let mine: Bool
    public var id: String { emoji }
}
public struct RoomLine: Decodable, Hashable, Identifiable, Sendable {
    public let id, groupId: Int64
    public let author: RoomPerson
    public let kind, content: String
    public let clientKey, fileName, contentType: String?
    public let sizeBytes: Int
    public let reply: RoomQuote?
    public let replyMissing: Bool
    public let mentionUid, mentionName: String?
    public let mentionsMe: Bool
    public let reactions: [RoomEmoji]
    public let mine, canRecall, canRemove, withdrawn: Bool
    public let sentAt: String
    public let poll: RoomPoll?
    /// A later visibility decision takes precedence over a stale embedded quote.
    public var visibleReply: RoomQuote? {
        guard !withdrawn, !replyMissing, let reply, reply.id > 0 else { return nil }
        return reply
    }
    public var mineEmoji: String? { reactions.first(where: \.mine)?.emoji }
    public var preview: String {
        if withdrawn { return "消息已撤回" }
        if kind == "POLL" { return "[群投票] " + CampusCard.line(content, limit: 80) }
        if kind == "IMAGE" { return "[图片]" }
        if kind == "FILE" { return "[文件] " + (fileName ?? "") }
        return CampusCard.line(content, limit: 100)
    }
    public var attachment: Bool {
        guard !withdrawn, id > 0, groupId > 0, let fileName, let contentType, !fileName.isEmpty,
              sizeBytes > 0, sizeBytes <= RoomFile.limit else { return false }
        if kind == "IMAGE" { return contentType == "image/jpeg" }
        return kind == "FILE" && RoomFile.format(fileName) == contentType
    }
    public var path: String { "groups/\(groupId)/messages/\(id)" }
}
public struct CampusRoom: Decodable, Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let about: String?
    public let theme: RoomTheme
    public let avatarUrl: String?
    public let entryMode: String
    public let memberCount: Int
    public let role: RoomRole
    public let favorite, quiet: Bool
    public let unread: Int
    public let mentioned: Bool
    public let preview: String?
    public let noticePending: Bool
    public let pendingRequests: Int
    public let updatedAt: String
    public let version, membershipVersion: Int
    public let joinedAt: String?
    public var discoverable: Bool { entryMode == "APPROVAL" }
    public var shareLink: CampusLink? { discoverable && role.active ? .group(id) : nil }
    public var alertTitle: String {
        if mentioned { return "有人 @我" }
        if role.staff && pendingRequests > 0 { return "入群申请" }
        return noticePending ? "群公告" : ""
    }
}
public struct RoomDetail: Decodable, Sendable {
    public let room: CampusRoom
    public let me: RoomPerson?
    public let muteAll, canSend, transferOffered: Bool
    public let successor: String?
    public let notice: RoomNotice?
    public let pinned: RoomLine?
    public let pendingReports: Int
    public let unreadStart, mentionTarget: Int64?
    public var joined: Bool { room.role.active && me?.role == room.role }
    public var canManage: Bool { joined && room.role.staff }
}
public struct RoomWindow: Decodable, Sendable {
    public let focus: Int64
    public let items: [RoomLine]
    public let earlier, later: Bool
    public func checked(group: Int64, message: Int64) throws -> Self {
        guard message > 0, focus == message, !items.isEmpty, items.count <= 41,
              items.allSatisfy({ $0.groupId == group && $0.id > 0 }),
              items.contains(where:{ $0.id == focus && !$0.withdrawn }),
              zip(items,items.dropFirst()).allSatisfy({ $0.id < $1.id }) else {
            throw URLError(.cannotParseResponse)
        }
        return self
    }
    public var original: RoomLine? { items.first { $0.id == focus && !$0.withdrawn } }
    public var before: Int64? {
        earlier ? items.first { $0.id < focus && !$0.withdrawn }?.id : nil
    }
    public var after: Int64? {
        later ? items.last { $0.id > focus && !$0.withdrawn }?.id : nil
    }
}
public struct RoomTicket: Identifiable, Decodable, Sendable {
    public let id: Int64
    public let reason, createdAt: String
    public let message: RoomLine
}
public struct GroupCounter: Decodable, Equatable, Sendable {
    public let unread, invitations, applications: Int
    public var total: Int { unread + invitations + applications }
    public static let empty = GroupCounter(unread: 0, invitations: 0, applications: 0)
}
public struct RoomFile: Hashable, Sendable {
    public let data: Data
    public let name, type: String
    public static let limit = 5 * 1024 * 1024
    public static func format(_ name: String) -> String? {
        ["pdf":"application/pdf", "txt":"text/plain", "md":"text/markdown"][(name as NSString).pathExtension.lowercased()]
    }
    public init(name: String, data: Data, photo: Bool = false) throws {
        let bad = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\"/\\:"))
        guard !data.isEmpty, data.count <= Self.limit, !name.contains(".."), name.utf16.count <= 160,
              name.rangeOfCharacter(from: bad) == nil else { throw Self.invalid }
        if photo {
            guard data.starts(with:[255,216,255]) else { throw Self.invalid }
            self.name = "Photo.jpg"; type = "image/jpeg"
        } else {
            guard let mime = Self.format(name) else { throw Self.invalid }
            if mime == "application/pdf" {
                guard data.starts(with: Data("%PDF-".utf8)),
                      String(decoding:data.suffix(1024),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("%%EOF") else { throw Self.invalid }
            } else {
                guard let text = String(data: data, encoding: .utf8),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !text.unicodeScalars.contains(where: { $0.value < 32 && ![9,10,13].contains($0.value) }) else { throw Self.invalid }
            }
            self.name = name; type = mime
        }
        self.data = data
    }
    private static var invalid: APIError { .server(code: "ROOM_FILE", message: "请选择 5 MB 以内的图片、PDF、TXT 或 Markdown 笔记", status: 400) }
}
