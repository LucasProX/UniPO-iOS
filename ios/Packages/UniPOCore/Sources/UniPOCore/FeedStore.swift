import Foundation
import Observation

@Observable
@MainActor
public final class FeedStore {
    public typealias PageLoader = (String, String?, Int) async throws -> PostPage
    public typealias StreamLoader = (String, String?, Int) async throws -> CampusStreamPage

    public private(set) var board = "recommend"
    public private(set) var items: [CampusStreamItem] = []
    public var posts: [PostView] { items.compactMap(\.post) }
    public private(set) var pageSequence = 0
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public private(set) var errorMessage: String?

    private var cursor: String?
    private var visited = Set<String>()
    private var generation = 0
    private var loadedPages = 0
    // Stored only in this authenticated view model. Never persist a paging token.
    private var bookmarks: [Int: String] = [:]
    private var maskedOrder: [String]?
    private var maskedCards: Set<Int64> = []
    // Retain only the version, never the content of an item that has left the feed.
    private var completedItems: [Int64:Int] = [:]
    public var requiresRefresh: Bool { loadedPages == 0 || maskedOrder != nil }
    /// A short or fully filtered page is not an empty campus. Do not prompt
    /// the student to be the first author while a next page still exists.
    public var waitingForFirstPage: Bool {
        items.isEmpty && errorMessage == nil && !hasMore && (isLoading || requiresRefresh)
    }

    public func retry() async {
        if hasMore { await loadMore() }
        else { await refresh(preservingWindow:requiresRefresh) }
    }
    private var identity: UInt64?
    private let loadPage: StreamLoader

    public static let followingBoard = "following"

    public init(loadStream: @escaping StreamLoader = { board, cursor, limit in
        try await APIClient.shared.campusStream(board: board, cursor: cursor, limit: limit)
    }) {
        loadPage = loadStream
    }

    /// Keep legacy PO-only consumers on the exact same cancellation and pagination state machine.
    public convenience init(loadPage: @escaping PageLoader) {
        self.init(loadStream: { board, cursor, limit in
            CampusStreamPage(try await loadPage(board, cursor, limit))
        })
    }

    public func clear(revision: UInt64? = nil) {
        generation += 1
        identity = revision
        loadedPages = 0
        bookmarks = [:]
        maskedOrder = nil
        maskedCards.removeAll()
        completedItems.removeAll()
        items = []
        cursor = nil
        visited.removeAll()
        hasMore = false
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
    }

    public func refresh(board requestedBoard: String? = nil, preservingWindow: Bool = false) async {
        let requestedBoard = requestedBoard ?? board
        if requestedBoard != board { clear(revision: identity) }
        board = requestedBoard
        generation += 1
        let requestGeneration = generation
        let depth = preservingWindow ? max(1, min(8, loadedPages)) : 1
        var previous = preservingWindow ? maskedOrder ?? items.map(\.id) : []
        var saved = preservingWindow && requestedBoard == "recommend" ? bookmarks : [:]
        var nextBookmarks: [Int: String] = [:]
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        defer { if generation == requestGeneration { isLoading = false } }
        do {
            var incoming: [CampusStreamItem] = []
            var position: String?
            var pages = 0
            var traversed = Set<String>()
            repeat {
                let read = CommunityMarks.shared.startRead()
                let bookmark = saved[pages]
                let page: CampusStreamPage
                do {
                    page = try await loadPage(requestedBoard, bookmark ?? position, 20)
                    if let bookmark { nextBookmarks[pages] = bookmark }
                } catch APIError.server(_, _, 400) where bookmark != nil {
                    guard generation == requestGeneration, !Task.isCancelled else { return }
                    // The bookmark expired. Resume once from the live forward chain.
                    saved = [:]
                    if pages == 0 { previous = [] }
                    page = try await loadPage(requestedBoard, position, 20)
                }
                guard generation == requestGeneration, !Task.isCancelled else { return }
                if requestedBoard == "recommend", let token = page.resumeCursor, !token.isEmpty {
                    nextBookmarks[pages] = token
                }
                reconcile(page, read: read)
                incoming += page.items
                pages += 1
                if page.hasMore, let next = page.nextCursor, !next.isEmpty, traversed.insert(next).inserted {
                    position = next
                } else { position = nil }
            } while position != nil && pages < depth
            let fresh = unique(incoming)
            if previous.isEmpty { items = fresh }
            else {
                // Restore reading order using fresh bodies only. Disappeared keys stay gone.
                let rank = Dictionary(uniqueKeysWithValues: previous.enumerated().map { ($0.element, $0.offset) })
                items = fresh.sorted { rank[$0.id, default: Int.max] < rank[$1.id, default: Int.max] }
            }
            maskedOrder = nil
            // Forget ids outside the active window. A fresh public invitation
            // can replace a former private file, but a stale edit cannot undo it.
            maskedCards.formIntersection(fresh.compactMap { item -> Int64? in
                guard let po = item.post, po.attachment?.requiresPreviewRefresh != true else { return nil }
                return po.id
            })
            bookmarks = nextBookmarks
            loadedPages = pages
            pageSequence += 1
            cursor = position
            visited = traversed
            hasMore = position != nil
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }

    public func loadMore() async {
        guard !isLoading, !isLoadingMore, hasMore, let cursor else { return }
        let requestGeneration = generation
        let requestedBoard = board
        isLoadingMore = true
        defer { if generation == requestGeneration { isLoadingMore = false } }
        errorMessage = nil
        do {
            let read = CommunityMarks.shared.startRead()
            let page = try await loadPage(requestedBoard, cursor, 20)
            guard generation == requestGeneration, !Task.isCancelled else { return }
            reconcile(page, read: read)
            items = unique(items + page.items)
            if requestedBoard == "recommend", loadedPages < 8, let token = page.resumeCursor, !token.isEmpty {
                bookmarks[loadedPages] = token
            }
            loadedPages += 1
            pageSequence += 1
            if page.hasMore, let next = page.nextCursor, !next.isEmpty, visited.insert(next).inserted {
                self.cursor = next
                hasMore = true
            } else {
                self.cursor = nil
                hasMore = false
            }
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }

    /// 本人删除帖子后就地移除，不打断当前分页位置。
    public func remove(postID: Int64) {
        items.removeAll { $0.post?.id == postID }
    }

    /// 本人编辑帖子后就地替换；改完需要重新审核的帖子不再出现在信息流里。
    public func replace(_ post: PostView) {
        if board == "recommend", isFinishedItem(post) { remove(postID:post.id); return }
        guard let index = items.firstIndex(where: { $0.post?.id == post.id }) else { return }
        let lane = CampusLane(rawValue: board)
        if post.status == "pending" || (lane != nil && post.board != "school") || (lane == .all && post.isLetter) ||
            (lane != nil && lane != .all && lane != post.campusLane) {
            items.remove(at: index)
        } else {
            var updated = post
            // A delayed count or edit notification may carry the old private
            // attachment. Only a fresh authorized page can restore a masked card.
            if maskedCards.contains(post.id), updated.attachment?.requiresPreviewRefresh == true {
                updated.attachment = items[index].post?.attachment
            }
            items[index] = .post(updated)
        }
    }

    public func remove(discussionID: Int64) {
        items.removeAll { $0.id == "T:\(discussionID)" }
    }

    public func replace(_ topic: ChannelTopic) {
        guard let index = items.firstIndex(where: { $0.id == "T:\(topic.id)" }),
              case .discussion(let previous, let name) = items[index],
              previous.circleId == topic.circleId, topic.parentId == nil else { return }
        items[index] = .discussion(topic, circleName: name)
    }

    private func reconcile(_ page: CampusStreamPage, read: UInt64) {
        guard let identity else { return }
        for case let .discussion(topic, _) in page.items {
            CommunityMarks.shared.accept(topic.saveMark, value: topic.saveValue, revision: identity, read: read)
            CommunityMarks.shared.accept(topic.heartMark, value: topic.heartValue, revision: identity, read: read)
        }
    }

    public func invalidateWindow(restartRanking: Bool = false) {
        generation += 1
        isLoading = false
        isLoadingMore = false
        if restartRanking {
            bookmarks = [:]
            maskedOrder = []
            loadedPages = 0
        } else if maskedOrder == nil { maskedOrder = items.prefix(160).map(\.id) }
        cursor = nil
        visited.removeAll()
        hasMore = false
    }

    /// An in-app detail can discover a removal on another device without
    /// delivering a local leave event. Cancel any older page and preserve the
    /// reading order, but never keep a private preview during reauthorization.
    public func returnedFromDetail() {
        guard isLoading || isLoadingMore || items.contains(where: { item in
            switch item {
            case .discussion: return true
            case .post(let post): return post.attachment?.requiresPreviewRefresh == true
            }
        }) else { return }
        remove(circleID: nil)
    }

    /// A block can also hide circles owned by that user. Withhold all private
    /// references until the server has re-evaluated the current membership.
    public func remove(blockedUID: String) {
        remove(circleID: nil)
        items.removeAll { $0.authorUID == blockedUID }
    }

    /// Mask private content while checking access again. A signed cursor cannot grant membership.
    public func remove(circleID: Int64? = nil) {
        if circleID == nil { invalidateWindow() }
        else {
            generation += 1
            isLoading = false
            isLoadingMore = false
        }
        items = items.compactMap { item in
            switch item {
            case .discussion(let topic, _):
                return circleID == nil || circleID == topic.circleId ? nil : item
            case .post(var post):
                guard let card = post.attachment, card.privateCircle || (circleID == nil && card.requiresPreviewRefresh) else { return item }
                switch card.target {
                case .resource(let group, _), .discussion(let group, _):
                    if let circleID, group != circleID { return item }
                default: break
                }
                maskedCards.insert(post.id)
                post.attachment = nil
                return .post(post)
            }
        }
    }

    /// Local resolution may beat the page that was already in flight. Only an
    /// explicit reopen at a newer version may reintroduce that notice.
    private func isFinishedItem(_ post:PostView) -> Bool {
        guard let wall = post.wall, wall.isItem else { return completedItems[post.id] != nil }
        if wall.state == "OPEN" {
            if let closedAt = completedItems[post.id] {
                guard wall.version > closedAt else { return true }
                completedItems[post.id] = nil
            }
            return false
        }
        if completedItems.count >= 512, completedItems[post.id] == nil, let old = completedItems.keys.first {
            completedItems[old] = nil
        }
        completedItems[post.id] = max(wall.version,completedItems[post.id] ?? 0)
        return true
    }

    private func unique(_ items: [CampusStreamItem]) -> [CampusStreamItem] {
        var ids = Set<String>()
        let lane = CampusLane(rawValue: board)
        return items.filter { item in
            if board == "recommend", let post = item.post, isFinishedItem(post) { return false }
            if let lane, lane != .letter {
                guard let post = item.post, post.board == "school", !post.isLetter,
                      lane == .all || lane == post.campusLane else { return false }
            }
            return ids.insert(item.id).inserted
        }
    }
}
