import Foundation
import Observation

public struct MarketCriteria: Equatable, Hashable {
    public let text, category, condition: String
    public let maxCents: Int?
    public let itemID: Int64?

    public init(text: String = "", category: String = "", condition: String = "",
                maxCents: Int? = nil, itemID: Int64? = nil) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = category == "全部" ? "" : category
        self.condition = condition
        self.maxCents = maxCents
        self.itemID = itemID
    }

    public var valid: Bool {
        let named = !text.isEmpty || !category.isEmpty || !condition.isEmpty
        if let maxCents, !(0...10000000).contains(maxCents) { return false }
        if let itemID { return itemID > 0 && maxCents != nil && !named }
        return (named || maxCents != nil) && text.utf16.count <= 60
            && text.rangeOfCharacter(from: .controlCharacters) == nil
            && (category.isEmpty || MarketItem.categories.contains(category))
            && (condition.isEmpty || MarketItem.conditions.contains(condition))
    }
    public var heading: String {
        if !text.isEmpty { return text }
        if !category.isEmpty { return category }
        if !condition.isEmpty { return condition }
        if let maxCents { return maxCents == 0 ? "免费送" : "¥\(CampusMoney.amount(maxCents)) 以内" }
        return "全部闲置"
    }
    public var summary: String {
        if itemID != nil, let maxCents { return "目标价 ¥" + CampusMoney.amount(maxCents) }
        var details = [category, condition]
        if let maxCents { details.append(maxCents == 0 ? "免费送" : "¥\(CampusMoney.amount(maxCents)) 以内") }
        let selected = details.filter { !$0.isEmpty && $0 != heading }
        return selected.isEmpty ? (maxCents == 0 ? "不限品类，只看免费送" : "不限其他条件")
            : selected.joined(separator: " · ")
    }
    public func sameWatch(as other: MarketCriteria) -> Bool {
        if let itemID { return itemID == other.itemID }
        return other.itemID == nil && text.caseInsensitiveCompare(other.text) == .orderedSame &&
            category == other.category && condition == other.condition && maxCents == other.maxCents
    }
    var fields: [String: Any] {
        var body: [String: Any] = [:]
        if !text.isEmpty { body["q"] = text }
        if !category.isEmpty { body["category"] = category }
        if !condition.isEmpty { body["condition"] = condition }
        if let itemID { body["itemId"] = itemID }
        if let maxCents { body["maxCents"] = maxCents }
        return body
    }
}

public struct MarketWatch: Decodable, Identifiable, Hashable {
    public let id: Int64
    public let q, category, condition: String
    public let maxCents: Int?
    public let itemId: Int64?
    public let itemTitle: String?
    public let unread: Int
    public let through: Int64
    public var criteria: MarketCriteria {
        MarketCriteria(text: q, category: category, condition: condition, maxCents: maxCents, itemID: itemId)
    }
    public var title: String { itemId == nil ? criteria.heading : (itemTitle ?? "物品暂不可见") }
    public var badge: String? {
        guard unread > 0 else { return nil }
        return itemId == nil ? "\(unread) 件更新" : "已到价"
    }
}

public struct MarketWatchBoard: Decodable {
    public let items: [MarketWatch]
    public let capacity: Int
    public var changes: Int { items.filter { $0.unread > 0 }.count }
    public var sorted: [MarketWatch] {
        items.sorted { a,b in
            if (a.unread > 0) != (b.unread > 0) { return a.unread > 0 }
            return a.id > b.id
        }
    }
}

public struct MarketHit: Decodable, Identifiable {
    public let item: MarketItem
    public let kind: String
    public let previousCents: Int?
    public let sequence: Int64
    public let unread: Bool
    public var id: Int64 { item.id }
    public var reason: String? {
        if kind == "DROP", let previousCents, previousCents > item.priceCents {
            return "降了 ¥" + CampusMoney.amount(previousCents - item.priceCents)
        }
        if kind == "RELIST" { return "重新在售" }
        return kind == "NEW" && unread ? "新上架" : nil
    }
}

/// Per-screen, memory-only. Neither search phrases nor target prices go into a route or defaults.
@Observable @MainActor
public final class MarketWatchStore {
    private var operation: UUID?
    private var identity: UInt64?
    private var value: MarketWatchBoard?
    public private(set) var issue: String?
    public private(set) var loading = false
    public init() {}

    public func board(for revision: UInt64) -> MarketWatchBoard? {
        identity == revision ? value : nil
    }

    public func clear() {
        operation = nil; identity = nil; value = nil; issue = nil; loading = false
    }

    public func reload(revision: UInt64, loader: () async throws -> MarketWatchBoard) async {
        if revision != identity { clear() }
        let ticket = UUID()
        operation = ticket
        identity = revision
        loading = true
        issue = nil
        defer { if ticket == operation { operation = nil; loading = false } }
        do {
            let result = try await loader()
            guard operation == ticket, !Task.isCancelled else { return }
            value = result
        } catch {
            guard operation == ticket, !Task.isCancelled else { return }
            value = nil
            issue = (error as? LocalizedError)?.errorDescription ?? "暂时没有加载成功"
        }
    }
}

extension APIClient {
    public func marketWatches() async throws -> MarketWatchBoard {
        try await request(path: "market/watches")
    }
    public func saveMarketWatch(_ filter: MarketCriteria, expectedSchoolId: Int64,
                                expectedRevision: UInt64? = nil) async throws -> MarketWatch {
        guard filter.valid else { throw URLError(.badURL) }
        return try await createInSchool("market/watches",body:filter.fields,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:expectedRevision)
    }
    public func marketHits(_ id: Int64, cursor: String? = nil) async throws -> CommunityPage<MarketHit> {
        try await request(path: "market/watches/\(id)/matches", query: parameters([:],cursor:cursor))
    }
    public func acknowledgeMarketWatch(_ watch: MarketWatch) async throws {
        guard watch.unread > 0, watch.through > 0 else { return }
        _ = try await request(path: "market/watches/\(watch.id)/seen", method: "PUT", body: ["through":watch.through]) as Bool
    }
    public func removeMarketWatch(_ id: Int64) async throws {
        _ = try await request(path: "market/watches/\(id)", method: "DELETE") as Bool
    }
}
