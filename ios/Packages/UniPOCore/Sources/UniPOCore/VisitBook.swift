import Foundation

/// Only successful openings of these three locations qualify. The device never stores a cover, title or author.
public enum VisitScope: String, CaseIterable, Identifiable, Sendable {
    case all = "全部", post = "PO", market = "闲置", topic = "兴趣圈"
    public var id: String { rawValue }
    var kind: String {
        switch self {
        case .post: return "POST"
        case .market: return "MARKET"
        case .topic: return "TOPIC"
        case .all: return ""
        }
    }
}

public struct CampusVisit: Codable, Hashable, Identifiable, Sendable {
    public let url: String
    public let at: Date
    public var id: String { url }
    public var link: CampusLink? {
        guard let raw = URL(string:url), let result = CampusLink(url:raw), result.attachmentURL == url else { return nil }
        switch result {
        case .post,.market,.discussion: return result
        default: return nil
        }
    }
    public var scope: VisitScope {
        switch link {
        case .post: return .post
        case .market: return .market
        case .discussion: return .topic
        default: return .all
        }
    }
    public init?(_ link: CampusLink, at: Date = Date()) {
        guard let url = link.attachmentURL, at.timeIntervalSince1970 > 0 else { return nil }
        self.url = url; self.at = at
        guard self.link == link else { return nil }
    }
}

public struct VisitBook: Codable, Equatable {
    public static let capacity = 200
    public private(set) var rows: [CampusVisit] = []
    public private(set) var paused = false
    public init() {}

    public func items(in scope: VisitScope) -> [CampusVisit] {
        scope == .all ? rows : rows.filter { $0.scope == scope }
    }

    /// Reopening a detail moves its address to the front. Return to a stable
    /// neighbour, not to the same address at its new position at the top.
    public func readingAnchor(scope: VisitScope, visible: Set<String>, opening: String? = nil) -> String? {
        let entries = items(in:scope)
        if let first = entries.first(where:{ visible.contains($0.url) && $0.url != opening }) { return first.url }
        guard let opening, let index = entries.firstIndex(where:{ $0.url == opening }) else { return nil }
        if index == 0 { return opening }
        return entries[index-1].url
    }

    public enum Change {
        case open(CampusVisit), pause(Bool), forget(String), clear(VisitScope)
    }

    mutating func apply(_ change: Change) {
        switch change {
        case .open(let value):
            guard !paused, value.link != nil else { return }
            rows.removeAll { $0.url == value.url }
            rows.insert(value,at:0)
            if rows.count > Self.capacity { rows.removeLast(rows.count - Self.capacity) }
        case .pause(let value): paused = value
        case .forget(let url): rows.removeAll { $0.url == url }
        case .clear(let scope): rows.removeAll { scope == .all || scope == $0.scope }
        }
    }

    /// Re-read the current document before every mutation. A sheet must not undo a parallel clear or pause.
    @MainActor @discardableResult public static func access(_ space: PrivateNotebook.Space,
                  _ change: Change? = nil, in notebook: PrivateNotebook? = nil) throws -> Self {
        guard space.owner > 0, space.school > 0 else { throw CocoaError(.fileWriteNoPermission) }
        let store = notebook ?? .shared
        let ids = try store.ids(space:space,shelf:.visits)
        guard ids.count <= 1 else { throw CocoaError(.fileReadCorruptFile) }
        let current = try ids.first.flatMap { try store.read(Self.self,space:space,shelf:.visits,id:$0) }
        var book = current?.value ?? .init()
        var seen = Set<String>()
        book.rows = Array(book.rows.filter { $0.at.timeIntervalSince1970 > 0 && $0.link != nil && seen.insert($0.url).inserted }.prefix(capacity))
        guard let change else { return book }
        book.apply(change)
        if book.rows.isEmpty && !book.paused {
            if let current { try store.remove(current,space:space,shelf:.visits) }
        } else if current?.value != book {
            _ = try store.save(book,space:space,shelf:.visits,previous:current)
        }
        return book
    }
}

public struct VisitCards: Decodable {
    let items: [CampusAttachment]
    func checked(_ visits: [CampusVisit]) throws -> [String:CampusAttachment] {
        guard (1...20).contains(visits.count), visits.count == items.count,
              Set(visits.map(\.url)).count == visits.count else { throw URLError(.cannotParseResponse) }
        var result = [String:CampusAttachment]()
        for (visit,card) in zip(visits,items) {
            if card.kind == "UNAVAILABLE" { continue }
            guard let target = visit.link, target == card.target, card.kind == visit.scope.kind, card.url == visit.url else {
                throw URLError(.cannotParseResponse)
            }
            result[visit.url] = card
        }
        return result
    }
}

public extension APIClient {
    func visibleVisits(_ visits: [CampusVisit], school: Int64) async throws -> [String:CampusAttachment] {
        guard school > 0, (1...20).contains(visits.count), Set(visits.map(\.url)).count == visits.count,
              visits.allSatisfy({ $0.link != nil }) else { throw URLError(.badURL) }
        let response: VisitCards = try await request(path:"posts/cards/preview",method:"POST",
                                                        body:["schoolId":school,"urls":visits.map(\.url)])
        return try response.checked(visits)
    }
}
