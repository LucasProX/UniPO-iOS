import Foundation
import Observation

/// One visible query at a time. A change of filters revokes the old cursor
/// and stale responses cannot reset the new list or its loading state.
@Observable @MainActor
public final class CommunityList<Entry: Decodable & Identifiable> {
    public private(set) var rows: [Entry] = []
    public private(set) var loading = false
    public private(set) var error: String?
    public private(set) var cursor: String?
    public private(set) var fetched = false
    private var operation: UUID?
    private var loadedPages = 0
    private var seenCursors = Set<String>()

    public init() {}

    /// Revoke in-flight requests when a membership or identity changes.
    public func clear(preservingWindow: Bool = false) {
        if !preservingWindow { loadedPages = 0 }
        operation = nil
        rows = []
        error = nil
        cursor = nil
        seenCursors.removeAll()
        fetched = false
        loading = false
    }

    public func update(_ value: Entry) {
        guard let index = rows.firstIndex(where: { $0.id == value.id }) else { return }
        rows[index] = value
    }

    public func remove(_ id: Entry.ID) {
        rows.removeAll { $0.id == id }
    }

    public func reload(clear: Bool = false, more: Bool = false, preservingWindow: Bool = false,
                       loader: (String?) async throws -> CommunityPage<Entry>) async {
        _ = await applyWindow(clear: clear, more: more, preservingWindow: preservingWindow, loader: loader)
    }

    /// True only when this read actually replaced or extended the visible rows.
    /// A superseded task can resume during a new read's empty window. It must
    /// never decide that a selected item vanished just because its loader ended.
    public func applyWindow(clear: Bool = false, more: Bool = false, preservingWindow: Bool = false,
                            loader: (String?) async throws -> CommunityPage<Entry>) async -> Bool {
        guard !Task.isCancelled, !more || (!loading && cursor != nil) else { return false }
        let request = UUID()
        operation = request
        let depth = preservingWindow && !more ? max(1, min(8, loadedPages)) : 1
        if clear { rows = []; fetched = false; loadedPages = 0 }
        if !more { cursor = nil; seenCursors.removeAll() }
        let position = more ? cursor : nil
        error = nil
        loading = true
        defer {
            if operation == request { operation = nil; loading = false }
        }
        do {
            var next = position
            var received = [Entry]()
            var count = 0
            var visited = seenCursors
            repeat {
                let result = try await loader(next)
                guard request == operation, !Task.isCancelled else { return false }
                received += result.items
                count += 1
                if result.hasMore {
                    guard let token = result.nextCursor, !token.isEmpty, visited.insert(token).inserted else {
                        throw URLError(.cannotParseResponse)
                    }
                    next = token
                } else { next = nil }
            } while count < depth && next != nil
            var seen = Set<Entry.ID>()
            rows = ((more ? rows : []) + received).filter { seen.insert($0.id).inserted }
            seenCursors = visited
            cursor = next
            loadedPages = (more ? loadedPages : 0) + count
            fetched = true
            return true
        } catch let issue {
            guard request == operation, !Task.isCancelled else { return false }
            error = (issue as? LocalizedError)?.errorDescription ?? "暂时无法加载，请重试"
            return false
        }
    }
}
