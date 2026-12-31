import Foundation

public struct MessageSource: Codable, Hashable, Identifiable {
    public let type: String
    public let id: Int64
    public let title: String
    public let priceCents: Int?
    public let circleName: String?
    public let circleId: Int64?
    public private(set) var postKind: String? = nil
    public private(set) var thumbnailUrl: String? = nil
    public private(set) var itemNote: String? = nil

    public var snapshot: Self {
        if type == "RESOURCE" {
            return Self(type:type,id:id,title:title,priceCents:nil,circleName:circleName,circleId:circleId)
        }
        var value = self
        value.thumbnailUrl = nil
        value.itemNote = nil
        return value
    }

    /// Price and title describe the original conversation. Only the decoration
    /// is live, and may be reused solely for the identical marketplace item.
    func updatedMarketVisuals(_ other: Self?) -> Self {
        guard type == "MARKET" else { return self }
        guard let other, other.intent == intent else { return snapshot }
        var result = self
        result.thumbnailUrl = other.thumbnailUrl
        result.itemNote = other.itemNote
        return result
    }

    public var label: String {
        switch type {
        case "MARKET": return "跳蚤市场"
        case "GROUP": return "群聊"
        case "CIRCLE": return circleName?.isEmpty == false ? circleName! : "兴趣圈"
        case "RESOURCE":
            let name = circleName?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            return name.isEmpty ? "圈内文件" : "圈内文件 · " + name
        case "POST":
            switch postKind {
            case "LETTER": return "校园来信"
            case "BUDDY": return "找搭子"
            case "QUESTION": return "校园求助"
            case "FOUND": return "招领"
            case "LOST": return "寻物"
            default: return "校园动态"
            }
        default: return "关联内容"
        }
    }

    public var key: String { "\(type)/\(id)" }
    public var intent: SourceIntent { SourceIntent(type: type, id: id) }

    /// Lookup and draft ownership use the stable address. Only a new message
    /// includes the amount the author actually saw, including a free listing.
    var offeredPrice: Int? {
        guard type == "MARKET", let priceCents, (0...10_000_000).contains(priceCents) else { return nil }
        return priceCents
    }

    func sendingIntent(revision: UInt64? = nil) -> SourceIntent {
        SourceIntent(type:type, id:id, expectedSourcePriceCents:offeredPrice, revision:revision)
    }

    /// A reference opens the member-only detail request, never a URL or a copy of the file.
    public var resourceLink: CampusLink? {
        guard type == "RESOURCE", id > 0, let circleId, circleId > 0 else { return nil }
        return .resource(circleId, id)
    }
}

/// The optional amount is a write precondition, never the authoritative price.
/// Sending metadata must not change which search, source or notebook row matches.
public struct SourceIntent: Equatable, Hashable {
    public let type: String
    public let id: Int64
    let expectedSourcePriceCents: Int?
    let revision: UInt64?
    public init(type: String, id: Int64) {
        self.init(type:type,id:id,expectedSourcePriceCents:nil,revision:nil)
    }
    fileprivate init(type:String,id:Int64,expectedSourcePriceCents:Int?,revision:UInt64?) {
        self.type = type
        self.id = id
        self.expectedSourcePriceCents = expectedSourcePriceCents
        self.revision = revision
    }
    public static func == (lhs:Self, rhs:Self) -> Bool { lhs.type == rhs.type && lhs.id == rhs.id }
    public func hash(into hasher:inout Hasher) { hasher.combine(type); hasher.combine(id) }
    public static func market(_ id: Int64) -> Self { Self(type: "MARKET", id: id) }
    public static func post(_ id: Int64) -> Self { Self(type: "POST", id: id) }
    public static func group(_ id: Int64) -> Self { Self(type: "GROUP", id: id) }
    public static func topic(_ id: Int64) -> Self { Self(type: "CIRCLE", id: id) }
    public static func resource(_ id: Int64) -> Self { Self(type: "RESOURCE", id: id) }
    public var key: String { "\(type)/\(id)" }
    public var searchable: Bool { id > 0 && InboxFilter.sources.contains(type) }
    func attaching(to fields: [String: Any]) -> [String: Any] {
        var result = fields
        result["sourceType"] = type
        result["sourceId"] = id
        return result
    }
}

/// Only carry the peer and the listing the student actually reviewed. The
/// negotiated handover price never replaces the listing price on a chat card.
public struct MarketInquiry: Sendable {
    private struct Listing: Sendable {
        let id: Int64
        let title: String
        let cents: Int
    }
    private let peerID: Int64
    fileprivate let peerUID: String
    private let listing: Listing?
    fileprivate var itemID: Int64? { listing?.id }

    private init?(peer: CampusPerson, viewer: Int64?, listing: Listing?) {
        guard let viewer, viewer > 0, peer.id > 0, peer.id != viewer,
              (1...32).contains(peer.uid.utf16.count),
              peer.uid.rangeOfCharacter(from:.whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        if let listing {
            guard listing.id > 0, (0...10_000_000).contains(listing.cents),
                  !listing.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        }
        peerID = peer.id
        peerUID = peer.uid
        self.listing = listing
    }

    public init?(item: MarketItem, viewer: Int64?, meeting: MarketMeeting? = nil) {
        guard item.version > 0, item.mine == (item.seller.id == viewer) else { return nil }
        let peer: CampusPerson
        switch item.status {
        case "LISTED":
            guard !item.mine, meeting == nil else { return nil }
            peer = item.seller
        case "RESERVED":
            guard !item.mine, let meeting, meeting.belongs(to:viewer,item:item.id),
                  item.matchesMeeting(meeting), meeting.seller.uid == item.seller.uid else { return nil }
            peer = item.seller
        case "SOLD":
            guard let meeting, item.completedDeal(meeting,viewer:viewer) else { return nil }
            peer = meeting.peer
        default: return nil
        }
        self.init(peer:peer,viewer:viewer,listing:Listing(id:item.id,title:item.title,cents:item.priceCents))
    }

    /// A completed receipt can outlive a deleted listing. It must go through
    /// the live item initializer above. Cancelled proposals open ordinary DMs.
    public init?(meeting: MarketMeeting, viewer: Int64?) {
        guard meeting.belongs(to:viewer) else { return nil }
        let listing: Listing?
        if meeting.pending {
            listing = Listing(id:meeting.itemId,title:meeting.title,cents:meeting.listingCents)
        } else if meeting.status == "CANCELLED" || meeting.status == "DECLINED" {
            listing = nil
        } else { return nil }
        self.init(peer:meeting.peer,viewer:viewer,listing:listing)
    }

    func verified(_ conversation: ConversationView) throws -> ConversationView {
        guard conversation.id > 0, conversation.peer.id == peerID, conversation.peer.uid == peerUID else {
            throw URLError(.cannotParseResponse)
        }
        guard let listing else {
            guard conversation.draftSource == nil else { throw URLError(.cannotParseResponse) }
            return conversation
        }
        // latestSource describes an earlier message and cannot identify this draft.
        guard let source = conversation.draftSource, source.intent == .market(listing.id),
              source.title == listing.title, let cents = source.offeredPrice else {
            throw URLError(.cannotParseResponse)
        }
        guard cents == listing.cents else {
            throw ToolIssue("标价已从 \(CampusMoney.price(listing.cents)) 变为 \(CampusMoney.price(cents))，请刷新物品后再联系。")
        }
        return conversation
    }
}

/// Created only from an authorized file view. Retain just enough identity to
/// verify the server's draft, even if the peer already has an unrelated chat.
public struct ResourceInquiry: Equatable, Sendable {
    public let circleID, fileID, authorID: Int64
    public let authorUID: String

    public init?(file: ChannelFile, viewer: Int64?) {
        guard let viewer, viewer > 0, file.id > 0, file.circleId > 0,
              file.author.id > 0, viewer != file.author.id,
              !file.author.uid.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        circleID = file.circleId
        fileID = file.id
        authorID = file.author.id
        authorUID = file.author.uid
    }

    public var source: SourceIntent { .resource(fileID) }

    public func verified(_ conversation: ConversationView) throws -> ConversationView {
        guard conversation.id > 0, conversation.peer.id == authorID, conversation.peer.uid == authorUID,
              let reference = conversation.draftSource, reference.resourceLink == .resource(circleID,fileID),
              reference.circleName?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false,
              !reference.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw URLError(.cannotParseResponse)
        }
        var draft = conversation
        draft.draftSource = reference.snapshot
        return draft
    }
}

/// A search is scoped to one conversation. Changing a reference narrows the
/// current text and attachment filter without entering or reading that chat.
public struct DirectHistoryQuery: Equatable, CustomStringConvertible {
    public let conversation: Int64
    public let text: String
    public let type: String?
    public let sourceID: Int64?
    public let kind: String?
    public var description: String { "DirectHistoryQuery(private)" }
    public init(_ conversation: Int64, text: String, type: String? = nil, sourceID: Int64? = nil, kind: String? = nil) {
        self.conversation = conversation
        self.text = text.trimmingCharacters(in:.whitespacesAndNewlines)
        self.type = type
        self.sourceID = sourceID
        self.kind = kind
    }
    public var idle: Bool { text.isEmpty && type == nil && sourceID == nil && kind == nil }
    public var valid: Bool {
        guard !idle, conversation > 0, text.utf16.count <= 60,
              text.rangeOfCharacter(from:.controlCharacters) == nil,
              kind == nil || kind == "IMAGE" || kind == "FILE" else { return false }
        if let sourceID { return SourceIntent(type:type ?? "",id:sourceID).searchable }
        return type == nil || type == "REFERENCE" || InboxFilter.sources.contains(type ?? "")
    }
    func body(cursor: String?) throws -> [String:Any] {
        guard valid else { throw URLError(.badURL) }
        var fields: [String:Any] = ["text":text,"limit":30]
        if let type { fields["sourceType"] = type }
        if let sourceID { fields["sourceId"] = sourceID }
        if let kind { fields["kind"] = kind }
        if let cursor {
            guard !cursor.isEmpty else { throw URLError(.badURL) }
            fields["cursor"] = cursor
        }
        return fields
    }
    func accepts(_ line: MessageView) -> Bool {
        guard line.id > 0, conversation == line.conversationId, kind == nil || kind == line.attachment?.kind else { return false }
        guard let type else { return sourceID == nil }
        guard let source = line.source, source.intent.searchable else { return false }
        return (type == "REFERENCE" || type == source.type) && (sourceID == nil || sourceID == source.id)
    }
}

public extension MessageView {
    /// A quoted reply carries its original source for lookup. Only a new
    /// inquiry should add the product, post or resource card to the transcript.
    var inlineInquiry: MessageSource? { replyToId == nil ? source : nil }

    func belongs(to thread: ConversationView, viewer: Int64?) -> Bool {
        guard let viewer, viewer > 0, thread.id > 0, thread.peer.id > 0, viewer != thread.peer.id,
              id > 0, conversationId == thread.id else { return false }
        return (senderId == viewer && receiverId == thread.peer.id) || (receiverId == viewer && senderId == thread.peer.id)
    }
}

/// Clip on grapheme boundaries, leaving the matching part visible even when
/// it occurs near the end of a long filename or a multi-line message.
public struct ChatExcerpt: Equatable, CustomStringConvertible {
    public let before, match, after: String
    public var description: String { "ChatExcerpt(private)" }
    public init(_ line: String, term: String, compact: Bool = false) {
        let word = term.trimmingCharacters(in:.whitespacesAndNewlines)
        let text = String(line.map { $0.isNewline ? " " : $0 })
        guard !word.isEmpty, let range = text.range(of:word,options:.caseInsensitive),
              range.lowerBound.samePosition(in:text) != nil, range.upperBound.samePosition(in:text) != nil else {
            before = text
            match = ""
            after = ""
            return
        }
        let lead = text[..<range.lowerBound]
        let visible = lead.suffix(compact ? 3 : 8)
        before = (visible.startIndex == text.startIndex ? "" : "…") + String(visible)
        match = String(text[range])
        after = String(text[range.upperBound...])
    }
}

extension ConversationPage {
    public var community: CommunityPage<ConversationView> {
        .init(items: items, nextCursor: nextCursor, hasMore: hasMore, limit: limit)
    }
}

extension MessagePage {
    public var community: CommunityPage<MessageView> {
        .init(items: items, nextCursor: nextCursor, hasMore: hasMore, limit: limit)
    }
}

protocol MarketDraftChecking {
    func marketDraft(peerUID:String, item:Int64, revision:UInt64) async throws -> ConversationView
}

extension APIClient: MarketDraftChecking {
    public func marketConversation(_ inquiry: MarketInquiry, expectedRevision: UInt64) async throws -> ConversationView {
        let thread: ConversationView
        if let item = inquiry.itemID {
            thread = try await marketDraft(peerUID:inquiry.peerUID,item:item,revision:expectedRevision)
        } else {
            thread = try await request(path:"messages/conversations",method:"POST",
                                       body:["peerUid":inquiry.peerUID],expectedRevision:expectedRevision)
        }
        try Task.checkCancellation()
        return try inquiry.verified(thread)
    }

    func marketDraft(peerUID:String, item:Int64, revision:UInt64) async throws -> ConversationView {
        try await request(path:"messages/conversations",method:"POST",
                          body:SourceIntent.market(item).attaching(to:["peerUid":peerUID]),expectedRevision:revision)
    }

    public func createConversation(peerUid: String, source: SourceIntent) async throws -> ConversationView {
        try await request(path: "messages/conversations", method: "POST", body: source.attaching(to: ["peerUid": peerUid]))
    }

    public func sendMessage(conversationId: Int64, content: String, clientMessageId: String,
                            source: SourceIntent?, replyToId: Int64? = nil) async throws -> MessageView {
        var fields: [String:Any] = ["content": content, "clientMessageId": clientMessageId]
        if let replyToId {
            guard replyToId > 0, source == nil else { throw URLError(.badURL) }
            fields["replyToId"] = replyToId
        }
        if let price = source?.expectedSourcePriceCents { fields["expectedSourcePriceCents"] = price }
        return try await request(path: "messages/conversations/\(conversationId)/messages", method: "POST",
                                 body: source?.attaching(to: fields) ?? fields, expectedRevision:source?.revision)
    }

    public func linkedConversations(type: String, id: Int64? = nil, cursor: String? = nil) async throws -> ConversationPage {
        guard InboxFilter.sources.contains(type), id.map({ $0 > 0 }) ?? true else { throw URLError(.badURL) }
        var query = [URLQueryItem(name: "sourceType", value: type)]
        if let id { query.append(.init(name: "sourceId", value: String(id))) }
        if let cursor { query.append(.init(name: "cursor", value: cursor)) }
        let result: ConversationPage = try await request(path: "messages/conversations/by-source", query: query)
        guard result.items.allSatisfy({ thread in
            guard thread.id > 0, let line = thread.matchedMessage, line.id > 0, line.conversationId == thread.id,
                  let source = line.source, source.type == type, source.id > 0 else { return false }
            return id == nil || source.id == id
        }) else { throw URLError(.cannotParseResponse) }
        return result
    }

    public func searchChat(_ conversation: Int64, text: String, sourceType: String? = nil,
                           sourceID: Int64? = nil, cursor: String? = nil, kind: String? = nil) async throws -> MessagePage {
        let filter = DirectHistoryQuery(conversation, text:text, type:sourceType, sourceID:sourceID, kind:kind)
        let result: MessagePage = try await request(path: "messages/conversations/\(conversation)/history/search",
                                                     method: "POST", body: filter.body(cursor:cursor))
        guard result.items.count <= 30, result.items.allSatisfy(filter.accepts),
              result.hasMore == (result.nextCursor != nil), result.nextCursor?.isEmpty != true
        else { throw URLError(.cannotParseResponse) }
        return result
    }

    public func chatContext(_ conversation: Int64, around message: Int64) async throws -> [MessageView] {
        guard conversation > 0, message > 0 else { throw URLError(.badURL) }
        let lines: [MessageView] = try await request(path: "messages/conversations/\(conversation)/history/\(message)")
        guard lines.allSatisfy({ $0.id > 0 && $0.conversationId == conversation }),
              Set(lines.map(\.id)).count == lines.count, lines.contains(where:{ $0.id == message })
        else { throw URLError(.cannotParseResponse) }
        return lines
    }
}
