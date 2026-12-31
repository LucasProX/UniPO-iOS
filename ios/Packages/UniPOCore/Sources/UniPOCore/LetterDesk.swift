import Foundation

public enum LetterTray: String, Decodable, CaseIterable, Identifiable, Sendable {
    case waiting, held, done
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .waiting: return "待领取"
        case .held: return "我在审"
        case .done: return "处理记录"
        }
    }
}

public enum LetterReviewAction: String, Identifiable, Sendable {
    case claim = "CLAIM", approve = "APPROVE", sendBack = "RETURN", release = "RELEASE", escalate = "ESCALATE"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .claim: return "领取"
        case .approve: return "通过并刊登"
        case .sendBack: return "退回并告知原因"
        case .release: return "交还信箱"
        case .escalate: return "转交复核"
        }
    }
}

public enum LetterReturn: String, CaseIterable, Identifiable, Sendable {
    case privacy="PRIVACY", consent="CONSENT", pressure="PRESSURE", ad="AD"
    public var id: String { rawValue }
    public var detail: String {
        switch self {
        case .privacy: return "请隐去姓名、联系方式、宿舍号等可识别信息"
        case .consent: return "涉及他人肖像或私聊，请先取得同意并去除私人内容"
        case .pressure: return "请避免点名施压、嘲讽或要求他人公开回应"
        case .ad: return "来信不刊登引流、广告或交易信息"
        }
    }
}

/// Read the text only while the current reviewer owns a valid assignment. No author identifiers or cache.
public struct ReviewLetter: Decodable, Sendable, Identifiable {
    public let id: Int64
    public let version: Int
    public let state: LetterTray
    public let submittedAt: String
    public let holdUntil: String?
    private let title: String?
    private let content: String?
    private let tags: [String]?
    private let images: [String]?
    public let result: String?
    public let decidedAt: String?

    public struct Manuscript: Sendable {
        public let title: String
        public let text: String
        public let images: [String]
        public let stamp: String
        public let expires: Date
    }

    public func read(at now: Date) -> Manuscript? {
        guard state == .held, let holdUntil, let end = ActivityTime.parse(holdUntil),
              end > now, let content else { return nil }
        return Manuscript(title: title ?? "校园来信", text: content, images: images ?? [],
                          stamp: tags?.dropFirst().first ?? "心意", expires: end)
    }
}

public struct DeskBatch: Decodable, Sendable {
    public let items: [ReviewLetter]
    public let nextCursor: String?
    public let leaseMinutes: Int
}

public extension APIClient {
    func reviewLetters(_ tray: LetterTray, cursor: String? = nil) async throws -> DeskBatch {
        var query = [URLQueryItem(name:"mode",value:tray.rawValue)]
        if let cursor { query.append(URLQueryItem(name:"cursor",value:cursor)) }
        return try await request(path:"governance/letters",query:query)
    }

    func actOnLetter(_ letter: ReviewLetter, _ action: LetterReviewAction, reason: LetterReturn? = nil) async throws {
        struct Outcome: Decodable { let state: String }
        var body: [String: Any] = ["version":letter.version,"action":action.rawValue]
        if let reason { body["category"] = reason.rawValue }
        let _: Outcome = try await request(path:"governance/letters/\(letter.id)",method:"PUT",body:body)
    }
}
