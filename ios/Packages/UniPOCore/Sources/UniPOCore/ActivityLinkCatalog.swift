import Foundation

/// Preserve the picker's attended → upcoming → school order across independent cursors.
/// The server matches descriptions and organizers that may not be in a card's title.
public struct ActivityLinkCatalog {
    public enum Area: String, CaseIterable, Identifiable, Sendable {
        case attended = "参加过", registered = "我报名的", school = "本校活动"
        public var id: Self { self }
    }

    public struct Section: Identifiable {
        public let id: Area
        public let items: [ActivityView]
        public let cursor: String?
    }

    private var pages: [Area: [ActivityView]] = [:]
    private var next: [Area: String] = [:]
    private var visited: [Area: Set<String>] = [:]
    public init() {}

    public var sections: [Section] {
        var seen = Set<Int64>()
        return Area.allCases.compactMap { area in
            let items = (pages[area] ?? []).filter { seen.insert($0.id).inserted }
            guard !items.isEmpty || next[area] != nil else { return nil }
            return Section(id: area, items: items, cursor: next[area])
        }
    }

    public func cursor(_ area: Area) -> String? { next[area] }

    public mutating func apply(_ page: ActivityPage, for area: Area, after cursor: String? = nil) throws {
        guard cursor == next[area], cursor != nil || pages[area] == nil else {
            throw ToolIssue("活动列表已变化，请刷新后再试。")
        }
        if page.hasMore {
            guard let token = page.nextCursor, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  visited[area, default: []].insert(token).inserted else {
                throw ToolIssue("活动列表已变化，请刷新后再试。")
            }
            next[area] = token
        } else {
            next[area] = nil
        }
        let valid = page.items.filter { $0.id > 0 && $0.phase != "CANCELLED" }
        pages[area, default: []].append(contentsOf: valid)
    }
}

public extension APIClient {
    func activityLinkPage(_ area: ActivityLinkCatalog.Area, query: ActivityFilters, cursor: String? = nil) async throws -> ActivityPage {
        switch area {
        case .attended: return try await myActivities(state: "history", cursor: cursor, q: query.text)
        case .registered: return try await myActivities(state: "upcoming", cursor: cursor, q: query.text)
        case .school: return try await activities(tab: "recommend", cursor: cursor, q: query.text)
        }
    }
}
