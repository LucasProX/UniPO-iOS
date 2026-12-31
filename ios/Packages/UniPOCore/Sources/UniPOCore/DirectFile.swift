import Foundation

public struct DirectFile: Codable, Hashable, Sendable {
    public let kind: String
    public let name, contentType: String?
    public let sizeBytes: Int?
    public var removed: Bool { kind == "REMOVED" }
    public var image: Bool { kind == "IMAGE" }
    public var available: Bool {
        guard let sizeBytes, (1...RoomFile.limit).contains(sizeBytes), let name, let contentType,
              !name.isEmpty, name.utf16.count <= 160, !name.contains(".."),
              name.rangeOfCharacter(from:CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/\\:"))) == nil else { return false }
        if image { return name == "Photo.jpg" && contentType == "image/jpeg" }
        return kind == "FILE" && RoomFile.format(name) == contentType
    }
    public var title: String {
        if removed { return "附件已收回" }
        guard available else { return "附件不可用" }
        return image ? "照片" : name ?? "文件"
    }
    static let recalled = DirectFile(kind:"REMOVED",name:nil,contentType:nil,sizeBytes:nil)
}

public extension MessageView {
    var attachmentPath: String { "messages/conversations/\(conversationId)/messages/\(id)/attachment" }
    var excerpt: String {
        guard let attachment else { return content }
        let marker = attachment.removed ? "[附件已收回]" : attachment.image ? "[图片]" : "[文件] " + attachment.title
        return content.isEmpty ? marker : marker + " " + content
    }
    var acceptsReply: Bool {
        id > 0 && (attachment?.removed != true || !content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
    }
    /// Never include a file name in a reply preview or in a local draft.
    var replyPreview: String {
        let marker = attachment.map { $0.removed ? "[附件已收回]" : $0.image ? "[图片]" : "[文件]" }
        return [marker,content].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" ")
    }
    var recalled: Self {
        guard attachment != nil else { return self }
        return Self(id:id,conversationId:conversationId,senderId:senderId,receiverId:receiverId,content:content,
                    read:read,createdAt:createdAt,clientMessageId:clientMessageId,source:source,attachment:.recalled,replyToId:replyToId)
    }
}

protocol DirectFileSending {
    func withdrawnFiles(conversation:Int64, messages:[Int64]) async throws -> [Int64]
    func sendDirectFile(conversationID:Int64, caption:String, key:String, source:SourceIntent?, file:RoomFile, replyToId:Int64?) async throws -> MessageView
}

extension APIClient: DirectFileSending {
    func withdrawnFiles(conversation:Int64, messages:[Int64]) async throws -> [Int64] {
        guard conversation > 0, (1...200).contains(messages.count), messages.allSatisfy({$0 > 0}) else {
            throw URLError(.badURL)
        }
        return try await request(path:"messages/conversations/\(conversation)/attachments/removed",
                                 method:"POST",body:["messageIds":messages])
    }

    public func sendDirectFile(conversationID:Int64, caption:String, key:String, source:SourceIntent?,
                               file:RoomFile, replyToId:Int64? = nil) async throws -> MessageView {
        var fields = ["clientMessageId":key,"content":caption]
        if let replyToId {
            guard replyToId > 0, source == nil else { throw URLError(.badURL) }
            fields["replyToId"] = String(replyToId)
        }
        if let source {
            fields["sourceType"] = source.type
            fields["sourceId"] = String(source.id)
            if let price = source.expectedSourcePriceCents { fields["expectedSourcePriceCents"] = String(price) }
        }
        let sent: MessageView = try await multipart(path:"messages/conversations/\(conversationID)/attachments",
                        fields:fields,query:[],filename:file.name,type:file.type,data:file.data,expectedRevision:source?.revision)
        guard sent.conversationId == conversationID, sent.clientMessageId == key, sent.attachment?.available == true, sent.replyToId == replyToId else {
            throw URLError(.cannotParseResponse)
        }
        return sent
    }

    public func directFileMessage(_ conversation:Int64, message:Int64) async throws -> MessageView {
        let history = try await chatContext(conversation,around:message)
        guard let line = history.first(where: { $0.id == message && $0.conversationId == conversation }),
              line.attachment?.available == true else {
            throw APIError.server(code:"FILE",message:"附件已收回或不可见",status:404)
        }
        return line
    }

    public func directFileBytes(_ line:MessageView) async throws -> Data {
        guard line.id > 0, line.conversationId > 0, let item = line.attachment, item.available,
              let mime = item.contentType, let name = item.name else { throw URLError(.badURL) }
        let url = AppConfig.apiBaseURL.appendingPathComponent(line.attachmentPath)
        let bytes = try await protectedBytes(url,limit:RoomFile.limit,type:mime)
        guard bytes.count == item.sizeBytes else { throw URLError(.cannotDecodeContentData) }
        return try RoomFile(name:name,data:bytes,photo:item.image).data
    }

    public func retractDirectFile(_ line:MessageView) async throws {
        guard line.id > 0, line.conversationId > 0, line.attachment?.available == true else { throw URLError(.badURL) }
        _ = try await request(path:line.attachmentPath,method:"DELETE") as Bool
    }
}
