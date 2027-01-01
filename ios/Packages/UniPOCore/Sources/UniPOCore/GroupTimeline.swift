import Foundation
import Observation

public enum ChatLookupResult: Equatable, Sendable {
    case found, unavailable, failed, interrupted
}

public enum InboxEntry: Identifiable {
    case direct(ConversationView)
    case room(CampusRoom)
    public var id: String {
        switch self {
        case .direct(let value): return "d-\(value.id)"
        case .room(let value): return "g-\(value.id)"
        }
    }
    public var unread: Int {
        switch self {
        case .direct(let value): return value.unreadCount ?? 0
        case .room(let value): return value.unread
        }
    }
    private var time: String {
        switch self {
        case .direct(let value): return value.lastMessageAt ?? ""
        case .room(let value): return value.updatedAt
        }
    }
    private var pinned: Bool {
        if case .room(let value) = self { return value.favorite }
        return false
    }
    public static func merge(direct: [ConversationView], rooms: [CampusRoom], unreadOnly: Bool = false) -> [InboxEntry] {
        let chats = direct.map(Self.direct) + rooms.filter(\.role.active).map(Self.room)
        return chats.filter { !unreadOnly || $0.unread > 0 }
            .map { ($0, ActivityTime.parse($0.time) ?? .distantPast) }
            .sorted { a,b in
                if a.0.pinned != b.0.pinned { return a.0.pinned }
                return a.1 == b.1 ? a.0.id < b.0.id : a.1 > b.1
            }.map(\.0)
    }
}

public struct GroupThreadPage: Decodable, Sendable {
    public let detail: RoomDetail
    public let items: [RoomLine]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int

    func validate(group: Int64, viewer: Int64?) throws {
        guard group > 0, detail.room.id == group, (1...50).contains(limit), items.count <= limit,
              hasMore ? nextCursor.map({ !$0.isEmpty && $0.utf8.count <= 180 }) == true : nextCursor == nil,
              items.allSatisfy({ $0.id > 0 && $0.groupId == group }),
              zip(items,items.dropFirst()).allSatisfy({ $0.id > $1.id }) else {
            throw URLError(.cannotParseResponse)
        }
        if detail.room.role.active {
            guard detail.joined, let person = detail.me, person.id > 0, !person.uid.isEmpty,
                  viewer == nil || viewer == person.id, let joined = person.joinedAt, !joined.isEmpty,
                  detail.room.joinedAt == nil || detail.room.joinedAt == joined,
                  detail.pinned == nil || detail.pinned?.groupId == group else {
                throw URLError(.cannotParseResponse)
            }
        } else {
            guard !detail.joined, items.isEmpty, !hasMore, detail.pinned == nil, detail.notice == nil else {
                throw URLError(.cannotParseResponse)
            }
        }
    }
}

public protocol GroupReading: Sendable {
    func groupThread(_ id: Int64, cursor: String?) async throws -> GroupThreadPage
    func groupSeen(_ id: Int64, through: Int64?, notice: Int?) async throws
}
extension APIClient: GroupReading {
    public func groupThread(_ id: Int64, cursor: String? = nil) async throws -> GroupThreadPage {
        guard id > 0 else { throw URLError(.badURL) }
        var query = [URLQueryItem(name:"limit",value:"30")]
        if let cursor { query.append(URLQueryItem(name:"cursor",value:cursor)) }
        return try await request(path:"groups/\(id)/thread",query:query)
    }
}

/// Every visible window is rebuilt from authenticated cursors on reconnect.
/// This also invalidates removed attachments, quotes, nicknames and reaction counts.
@Observable @MainActor
public final class GroupTimeline {
    public let id: Int64
    public private(set) var detail: RoomDetail?
    public private(set) var rows: [RoomLine] = []
    public private(set) var cursor: String?
    public private(set) var issue: String?
    public private(set) var loading = false
    public private(set) var reading = false
    private let source: any GroupReading
    private var epoch = UUID()
    private var lastSeen: Int64 = 0
    private var shownPages = 1
    private var recheck = false

    public init(id: Int64, source: any GroupReading = APIClient.shared) {
        self.id = id
        self.source = source
    }
    public func reset() {
        epoch = UUID(); loading = false; reading = false
        recheck = false; detail = nil; issue = nil; viewer = nil
        clearHistory()
    }
    public func suspend() {
        let owner = viewer
        reset()
        viewer = owner
    }
    private func clearHistory() {
        seatEpoch = UUID()
        cursor = nil; rows.removeAll()
        shownPages = 1; lastSeen = 0
    }
    private var viewer: Int64?
    public private(set) var seatEpoch = UUID()

    public func load(more: Bool = false, as account: Int64? = nil) async {
        if let account {
            guard account > 0 else { reset(); return }
            if viewer != nil && viewer != account { reset() }
            viewer = account
        }
        if loading {
            if !more { recheck = true }
            return
        }
        if more && (cursor == nil || detail?.joined != true) { return }
        let run = epoch
        loading = true
        defer { if run == epoch { loading = false } }
        var append = more
        repeat {
            issue = nil
            recheck = false
            do {
                var page = append ? shownPages : 0
                var target = append ? page + 1 : shownPages
                var token = append ? cursor : nil
                var entries: [RoomLine] = append ? rows : []
                var snapshot = detail
                var seen = Set(entries.map(\.id))
                var visited = Set<String>()
                if let token { visited.insert(token) }
                repeat {
                    let result = try await source.groupThread(id,cursor:token)
                    guard run == epoch, !Task.isCancelled else { return }
                    try result.validate(group:id,viewer:viewer)
                    let info = result.detail
                    let different = snapshot?.me?.joinedAt != info.me?.joinedAt || snapshot?.me?.id != info.me?.id ||
                                    snapshot?.me?.uid != info.me?.uid
                    if !info.joined {
                        clearHistory()
                        detail = info
                        snapshot = info
                        entries = []; token = nil; page = 1
                        break
                    }
                    if different {
                        clearHistory()
                        detail = nil
                        target = 1
                        // A cursor owned by the former membership must never seed the new one.
                        if token != nil {
                            entries = []; page = 1; token = nil
                            recheck = true
                            break
                        }
                    }
                    if page == 0 || append { snapshot = info }
                    let added = result.items.filter { seen.insert($0.id).inserted }
                    if let first = added.first, let last = entries.last, first.id >= last.id { throw URLError(.cannotParseResponse) }
                    entries += added
                    page += 1
                    if result.hasMore {
                        guard let next = result.nextCursor, visited.insert(next).inserted else {
                            throw URLError(.cannotParseResponse)
                        }
                        token = next
                    } else { token = nil }
                } while page < target && token != nil
                guard run == epoch, !Task.isCancelled else { return }
                if !recheck {
                    detail = snapshot
                    rows = entries; cursor = token; shownPages = page
                }
            } catch {
                guard run == epoch, !Task.isCancelled else { return }
                if Self.denied(error) || (error as? URLError)?.code == .cannotParseResponse || error is DecodingError {
                    clearHistory()
                    detail = nil
                }
                issue = error.localizedDescription
            }
            append = false
        } while recheck && !Task.isCancelled && run == epoch
    }
    /// The only materialized messages are pages authorized for this seat.
    /// A sparse page may still have an older cursor. Never bridge two seats.
    public func locate(message: Int64) async -> ChatLookupResult {
        guard message > 0, detail?.joined == true else { return .unavailable }
        let session = seatEpoch
        var visited = Set<String>()
        while !Task.isCancelled && seatEpoch == session && detail?.joined == true {
            if let current = rows.first(where: { $0.id == message }) {
                return current.groupId == id && !current.withdrawn ? .found : .unavailable
            }
            if loading {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return .interrupted }
                continue
            }
            guard let next = cursor, rows.last.map({ $0.id > message }) ?? true else { return .unavailable }
            guard visited.insert(next).inserted else { return .failed }
            await load(more: true)
            if issue != nil && session == seatEpoch { return .failed }
        }
        return .interrupted
    }

    public static func denied(_ error: Error) -> Bool {
        guard let error = error as? APIError else { return false }
        switch error {
        case .unauthorized: return true
        case .server(_,_,let status): return [401,403,404].contains(status)
        default: return false
        }
    }
    public func awaitingRead(_ id: Int64) -> Bool {
        detail?.joined == true && (detail?.room.unread ?? 0) > 0 && rows.first?.id == id && id > lastSeen
    }
    /// Only the latest *visible* line may advance the receipt. Notice acknowledgment is always explicit.
    @discardableResult public func read(visible id: Int64, foreground: Bool) async -> Bool {
        guard foreground, !Task.isCancelled, !reading, awaitingRead(id) else { return false }
        let run = epoch
        let seat = seatEpoch
        reading = true
        defer { if run == epoch { reading = false } }
        do {
            try await source.groupSeen(self.id,through:id,notice:nil)
            guard run == epoch, seatEpoch == seat, !Task.isCancelled else { return false }
            lastSeen = max(lastSeen,id)
            return true
        } catch {
            if run == epoch && seatEpoch == seat && Self.denied(error) {
                // Invalidate even a slower load that captured the previous membership.
                suspend()
                issue = error.localizedDescription
                if !Task.isCancelled { await load() }
            }
            return false
        }
    }
}

public struct RoomDraft: Codable, Equatable {
    public let room: Int64
    public let joinedAt, text, clientKey: String
    public let attached: Bool
    public let reference: Int64?
    public let recipient: String?
    public init(room: Int64, joinedAt: String, text: String, clientKey: String, attached: Bool, reference: Int64? = nil, recipient: String? = nil) {
        self.room = room; self.joinedAt = joinedAt; self.text = text
        self.clientKey = clientKey; self.attached = attached
        self.reference = reference; self.recipient = recipient
    }
    public func retryKey() -> String { attached ? UUID().uuidString : clientKey }
    @MainActor public static func find(room: Int64, joinedAt: String, space: PrivateNotebook.Space,
                                      in store: PrivateNotebook) throws -> PrivateNotebook.Entry<RoomDraft>? {
        guard space.owner > 0, room > 0, !joinedAt.isEmpty else { return nil }
        for id in try store.ids(space:space,shelf:.groups) {
            guard let draft = try store.read(Self.self,space:space,shelf:.groups,id:id),
                  draft.value.room == room else { continue }
            if draft.value.joinedAt == joinedAt { return draft }
            try store.remove(draft,space:space,shelf:.groups)
        }
        return nil
    }
}
