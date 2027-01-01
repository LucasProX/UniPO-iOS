import Foundation

public struct CommunityPage<Entry: Decodable>: Decodable {
    public let items: [Entry]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int
    /// Present on the first page of a newly ranked recommendation band.
    public let resumeCursor: String?

    public init(items: [Entry], nextCursor: String?, hasMore: Bool, limit: Int, resumeCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.limit = limit
        self.resumeCursor = resumeCursor
    }
}

public struct CampusPerson: Codable, Hashable, Identifiable {
    public let id: Int64
    public let uid: String
    public let nickname: String
    public let avatarUrl: String?
}

public struct CommunityPhoto: Codable, Hashable, Identifiable {
    public let id: Int64
    public let url: String
}

public enum CampusMoney {
    /// Whole cents, without a floating-point round trip. A free handover is valid.
    public static func cents(_ input: String) -> Int? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let pieces = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count), !pieces[0].isEmpty,
              pieces.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let whole = Int(pieces[0]), (0...100000).contains(whole) else { return nil }
        var fraction = 0
        if pieces.count == 2 {
            guard (1...2).contains(pieces[1].count), let value = Int(pieces[1]) else { return nil }
            fraction = value * (pieces[1].count == 1 ? 10 : 1)
        }
        let total = whole * 100 + fraction
        return total <= 10_000_000 ? total : nil
    }
    public static func amount(_ cents: Int) -> String {
        if cents % 100 == 0 { return String(cents / 100) }
        if cents % 10 == 0 { return "\(cents / 100).\(cents % 100 / 10)" }
        return "\(cents / 100)." + String(format: "%02d", cents % 100)
    }
    public static func price(_ cents: Int) -> String {
        cents == 0 ? "免费送" : "¥" + amount(cents)
    }
}

public struct MarketItem: Codable, Hashable, Identifiable {
    public static let categories = ["教材书籍", "数码电子", "生活用品", "运动户外", "服饰配件", "文具手作", "其他"]
    public static let conditions = ["全新", "几乎全新", "轻微使用", "明显使用", "有瑕疵"]
    public static let handovers = ["校内面交", "当面自提", "校门交接"]
    public let id: Int64
    public let seller: CampusPerson
    public let title, description, category, condition: String
    public let priceCents: Int
    public let originalPriceCents: Int?
    public let handover, location, status: String
    public let version: Int
    public let photos: [CommunityPhoto]
    public let favoriteCount: Int
    public let favorite, mine: Bool
    public let createdAt, updatedAt: String
    // Omitted by earlier servers. This may restrict a seller action, never grant one.
    public private(set) var canDelete: Bool? = nil
    public var active: Bool { status == "LISTED" || status == "RESERVED" }
    public var editable: Bool { mine && ["LISTED", "OFFLINE"].contains(status) }
    public var stateName: String {
        ["LISTED": "在售", "RESERVED": "暂不在售", "OFFLINE": "已下架", "SOLD": "已售", "REMOVED": "已移除"][status] ?? "已结束"
    }
}

public struct ExchangeSummary: Decodable {
    public let listed, reserved, offline, sold, favorites, needsReply, toMeet, toReceive: Int
}

public struct MarketMeeting: Decodable, Identifiable, Hashable {
    public let id, itemId: Int64
    public let title: String
    public let priceCents: Int
    public let buyer, seller: CampusPerson
    public let status: String
    public let selling: Bool
    public let meetAt, place: String
    public let listingCents: Int
    public let proposedBySeller: Bool
    public let revision: Int
    public let receivedAt, myThanks, peerThanks: String?
    public var peer: CampusPerson { selling ? buyer : seller }
    public var needsReply: Bool { status == "REQUESTED" && selling != proposedBySeller }
    public var pending: Bool { status == "REQUESTED" || status == "ACCEPTED" }
    public var stateName: String {
        switch status {
        case "REQUESTED": return needsReply ? "等待你确认" : "等待对方确认"
        case "ACCEPTED": return "已约好"
        case "DECLINED": return "未接受"
        case "COMPLETED": return receivedAt != nil ? "已收货" : "待买家确认"
        default: return "已取消"
        }
    }
}

public struct CampusCircle: Codable, Hashable, Identifiable {
    public let id: Int64
    public let owner: CampusPerson
    public let name, category, description: String
    public let announcement: String?
    public let memberCount, topicCount, resourceCount: Int
    public let joined, mine: Bool
    public let canManage, uploadManagersOnly: Bool?
    public var manages: Bool { mine || canManage == true }
    public var mayShare: Bool { manages || uploadManagersOnly != true }
    public let version: Int
    public let createdAt: String
    public var cover: String?
    public var coverPhoto: CircleCover? { CircleCover(cover,circle:id) }
}

public struct ChannelSection: Codable, Hashable, Identifiable {
    public let id, circleId: Int64
    public let name, description: String
    public let announcementsOnly: Bool
    public let version: Int
}

public struct ChannelMember: Decodable, Hashable, Identifiable {
    public let id: Int64
    public let user: CampusPerson
    public let membership, joinedAt: String
}

public struct ChannelTopic: Decodable, Hashable, Identifiable {
    public let id, circleId: Int64
    public let parentId: Int64?
    public let author: CampusPerson
    public let title, content: String
    public let pinned: Bool
    public let replies: Int
    public let sectionId: Int64?
    public let sectionName: String?
    public let canManage, liked, favorite, repliesLocked: Bool?
    public let likeCount: Int?
    public let photos: [CommunityPhoto]?
    public let file: ChannelFile?
    public var labels: [String]?
    public var rootReplyId, replyToId: Int64?
    public var replyTo: CampusPerson?
    public let canDelete: Bool
    public let createdAt: String
}

public struct ChannelFile: Codable, Hashable, Identifiable {
    public let favorite: Bool?
    public let id, circleId: Int64
    public let author: CampusPerson
    public let title: String
    public let description: String?
    public let fileName, contentType: String
    public let sizeBytes: Int
    public let canDelete: Bool
    public let createdAt: String
    public var fileExtension: String { (fileName as NSString).pathExtension.lowercased() }
}

public struct CommunityFlag: Decodable, Hashable, Identifiable {
    public let id, objectId: Int64
    public let kind, reason, status, createdAt: String
    public let decision, decidedAt, appealState, reviewedAt: String?
    public var progress: String {
        if appealState == "PENDING" { return "复核中" }
        return ["OPEN": "待核实", "DISMISSED": "未下架", "REMOVED": "已下架", "RESTORED": "已撤销处理"][status] ?? "已处理"
    }
}

public struct CommunityAction: Decodable, Hashable, Identifiable {
    public let id, objectId: Int64
    public let kind, title, reason, decidedAt, state: String
    public let appealUntil, statement, appealedAt, review, reviewedAt: String?
    public let canAppeal: Bool
    public var progress: String {
        ["AVAILABLE": "可以申诉", "PENDING": "等待复核", "RESTORED": "已撤销处理",
         "UPHELD": "维持原处理", "EXPIRED": "已过申诉期"][state] ?? "查看处理结果"
    }
}

public enum CommunityReceipt: Decodable {
    case report(CommunityFlag)
    case action(CommunityAction)

    private enum CodingKeys: String, CodingKey { case report, action }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        switch (try box.decodeIfPresent(CommunityFlag.self, forKey: .report),
                try box.decodeIfPresent(CommunityAction.self, forKey: .action)) {
        case (let report?, nil): self = .report(report)
        case (nil, let notice?): self = .action(notice)
        default: throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "无法确认处理记录归属"))
        }
    }
}

public struct ReviewAttachment: Decodable, Identifiable, Hashable {
    public let slot: Int
    public let displayName, type: String
    public var id: Int { slot }
    public var supported: Bool {
        (0..<9).contains(slot) && ["image/jpeg", "text/markdown", "text/plain", "application/pdf"].contains(type)
    }
}

public struct CommunityEvidence: Decodable {
    public let flag: CommunityFlag
    public let text: String
    public let circleId: Int64?
    public let active: Bool
    public let changed: Bool?
    public let attachments: [ReviewAttachment]?
    public let statement, appealedAt: String?
    public var appeal: Bool { flag.appealState == "PENDING" }
}

public enum CommunityObject: String, Codable, Hashable {
    case market = "MARKET"
    case circle = "CIRCLE"
    case topic = "TOPIC"
    case resource = "RESOURCE"
    public var title: String {
        switch self {
        case .market: return "闲置物品"
        case .circle: return "兴趣圈"
        case .topic: return "圈内发言"
        case .resource: return "共享文件"
        }
    }
}

public enum CommunityText {
    /// Same UTF-16 limit as the API. Avoid splitting emoji or combining marks.
    public static func searchKey(_ value: String) -> String {
        var used = 0
        return String(value.prefix { character in
            used += character.utf16.count
            return used <= 60
        })
    }
}
