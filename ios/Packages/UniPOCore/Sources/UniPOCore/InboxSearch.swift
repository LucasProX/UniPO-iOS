import Foundation
import Observation

public enum InboxContent: String, CaseIterable, Sendable {
    case all = "ALL", photo = "IMAGE", file = "FILE", poll = "POLL"
    public var label: String {
        switch self {
        case .all: return "全部"
        case .photo: return "照片"
        case .file: return "文件"
        case .poll: return "群投票"
        }
    }
}

public enum InboxArea: String, Sendable, CaseIterable, Identifiable {
    case direct, groups
    public var id: String { rawValue }
}

public struct InboxFilter: Equatable, Sendable, CustomStringConvertible {
    public let text: String
    public let kind: InboxContent
    public let sourceType: String?
    public let sourceID: Int64?
    public var description: String { "InboxFilter(private)" }
    public static let maximum = 12
    public init(text: String, kind: InboxContent = .all, sourceType: String? = nil, sourceID: Int64? = nil) {
        self.text = text.trimmingCharacters(in:.whitespacesAndNewlines)
        self.kind = kind
        self.sourceType = sourceType
        self.sourceID = sourceID
    }
    public var valid: Bool {
        guard text.utf16.count <= 60, text.rangeOfCharacter(from:.controlCharacters) == nil,
              !text.isEmpty || kind != .all || sourceType != nil else { return false }
        if let sourceType {
            guard Self.sources.contains(sourceType), kind != .poll else { return false }
        }
        if let sourceID { return sourceID > 0 && sourceType != nil }
        return true
    }
    static let sources: Set<String> = ["POST","MARKET","CIRCLE","RESOURCE","GROUP"]
    public func includes(_ area: InboxArea) -> Bool {
        valid && (area == .groups ? sourceType == nil : kind != .poll)
    }
    func request(for area: InboxArea, cursor: String?) throws -> [String:Any] {
        guard includes(area) else { throw URLError(.badURL) }
        var body: [String:Any] = ["text":text,"kind":kind.rawValue,"limit":Self.maximum]
        if let sourceType { body["sourceType"] = sourceType }
        if let sourceID { body["sourceId"] = sourceID }
        if let cursor {
            guard !cursor.isEmpty, cursor.utf8.count <= 100 else { throw URLError(.badURL) }
            body["cursor"] = cursor
        }
        return body
    }
}

public struct InboxHit: Decodable, Hashable, Identifiable, Sendable, CustomStringConvertible {
    public let id: Int64
    public let title: String
    public let uid, avatarUrl: String?
    public let theme: RoomTheme?
    public let messageId: Int64?
    public let kind, excerpt: String
    public let sourceType, matchedAt: String?
    public var description: String { "InboxHit(private)" }
    func validate(for filter: InboxFilter, in area: InboxArea) throws {
        guard id > 0, !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, filter.includes(area),
              ["NAME","TEXT","IMAGE","FILE","POLL"].contains(kind),
              (filter.kind == .all || filter.kind.rawValue == kind),
              (filter.sourceType == nil || sourceType == filter.sourceType),
              sourceType.map(InboxFilter.sources.contains) ?? true else { throw URLError(.cannotParseResponse) }
        switch area {
        case .direct:
            guard uid?.isEmpty == false, theme == nil, kind != "POLL" else { throw URLError(.cannotParseResponse) }
        case .groups:
            guard uid == nil, theme != nil, sourceType == nil else { throw URLError(.cannotParseResponse) }
        }
        if kind == "NAME" {
            guard messageId == nil, excerpt.isEmpty, matchedAt == nil, sourceType == nil, !filter.text.isEmpty else {
                throw URLError(.cannotParseResponse)
            }
        } else {
            guard let messageId, messageId > 0, let matchedAt, ActivityTime.parse(matchedAt) != nil else {
                throw URLError(.cannotParseResponse)
            }
        }
    }
}

public struct InboxSearchPage: Decodable, Sendable {
    public let items: [InboxHit]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int
}

public protocol InboxSearching: Sendable {
    func inboxSearch(_ filter: InboxFilter, in area: InboxArea, cursor: String?) async throws -> InboxSearchPage
}

extension APIClient: InboxSearching {
    public func inboxSearch(_ filter: InboxFilter, in area: InboxArea, cursor: String?) async throws -> InboxSearchPage {
        let path = area == .groups ? "groups/search" : "messages/conversations/search"
        return try await request(path:path,method:"POST",body:filter.request(for:area,cursor:cursor))
    }
}

/// Separate pages and errors for people and groups. This path never issues a receipt.
@Observable @MainActor
public final class InboxMatches {
    public let area: InboxArea
    public private(set) var items: [InboxHit] = []
    public private(set) var loading = false
    public private(set) var fetched = false
    public private(set) var issue: String?
    public private(set) var filter: InboxFilter?
    public var hasMore: Bool { cursor != nil }
    private let api: any InboxSearching
    private var cursor: String?
    private var visited = Set<String>()
    private var run = UUID()
    private var scheduled: Task<Void,Never>?
    private var nextAllowed = Date.distantPast
    private var recheckPending = false

    public init(_ area: InboxArea, api: any InboxSearching = APIClient.shared) {
        self.area = area
        self.api = api
    }

    public func reset() {
        scheduled?.cancel()
        scheduled = nil
        nextAllowed = .distantPast
        recheckPending = false
        run = UUID()
        items = []
        cursor = nil
        visited = []
        issue = nil
        filter = nil
        loading = false
        fetched = false
    }

    /// Coalesce a busy room's events. Never reset the other list or jump back to page one.
    public func scheduleRecheck() {
        guard filter != nil, scheduled == nil else { return }
        if loading { recheckPending = true; return }
        let delay = max(0, min(120, nextAllowed.timeIntervalSinceNow))
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(Int(1000 * delay))) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.scheduled = nil
            await self.recheck()
        }
    }

    public func withdraw(thread: Int64, message: Int64) {
        guard area == .direct, filter != nil else { return }
        // A withdrawal may race a page or a fresh snapshot. Invalidate the in-flight response.
        run = UUID()
        loading = false
        items.removeAll { $0.id == thread && $0.messageId == message }
        scheduleRecheck()
    }

    func recheck() async {
        guard let filter else { return }
        if loading { recheckPending = true; return }
        let depth = max(1, visited.count + (cursor == nil ? 1 : 0))
        nextAllowed = Date().addingTimeInterval(Double(max(3, depth * 2)))
        await fetch(filter,more:false,depth:depth)
    }

    public func search(_ request: InboxFilter, more: Bool = false) async {
        await fetch(request,more:more,depth:nil)
    }

    private func fetch(_ request: InboxFilter, more: Bool, depth: Int?) async {
        guard !Task.isCancelled else { return }
        if more {
            guard filter == request, hasMore, !loading else { return }
        } else if depth == nil { reset() }
        guard request.includes(area) else { return }
        filter = request
        loading = true
        issue = nil
        let epoch = UUID()
        run = epoch
        defer {
            if epoch == run {
                loading = false
                if recheckPending {
                    recheckPending = false
                    scheduleRecheck()
                }
            }
        }
        do {
            var token = more ? cursor : nil
            var seen = more ? visited : []
            var next = more ? items : []
            var ids = Set(next.map(\.id))
            var count = 0
            repeat {
                let result = try await api.inboxSearch(request,in:area,cursor:token)
                guard epoch == run, !Task.isCancelled else { return }
                guard result.limit == InboxFilter.maximum, result.items.count <= result.limit,
                      result.hasMore == (result.nextCursor != nil) else { throw URLError(.cannotParseResponse) }
                if let mark = result.nextCursor {
                    guard !mark.isEmpty, mark.utf8.count <= 100, seen.insert(mark).inserted else {
                        throw URLError(.cannotParseResponse)
                    }
                }
                for hit in result.items {
                    try hit.validate(for:request,in:area)
                    if ids.insert(hit.id).inserted { next.append(hit) }
                }
                token = result.nextCursor
                count += 1
                // The server inspects a bounded window. A sparse page can legitimately contain no matches.
            } while token != nil && (depth.map { count < $0 } ?? (count < 3 && next.count == items.count))
            cursor = token
            visited = seen
            items = next
            fetched = true
        } catch {
            guard epoch == run, !Task.isCancelled else { return }
            if depth != nil || GroupTimeline.denied(error) || (error as? URLError)?.code == .cannotParseResponse || error is DecodingError {
                items = []; cursor = nil; visited = []
            }
            issue = "暂时无法查看搜索结果，请重试。"
        }
    }
}
