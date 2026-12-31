import Foundation
import Observation

public struct PostCommentRow: Codable, Identifiable, Equatable {
    public let id, rootId: Int64
    public let comment: CommentView
    public let childCount: Int
    public let replyToName: String?
    public let missingParent: Bool
}

public struct PostCommentPage: Codable {
    public let items: [PostCommentRow]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit, total: Int
    public let anchorRootId: Int64?
}

public struct PostCommentQuery: Equatable {
    public let post: Int64
    public let root, anchor: Int64?
    public let cursor: String?
    public var parameters: [URLQueryItem] {
        var fields = [URLQueryItem(name:"limit",value:"20")]
        if let root { fields.append(.init(name:"rootId",value:String(root))) }
        if let anchor { fields.append(.init(name:"anchorId",value:String(anchor))) }
        if let cursor { fields.append(.init(name:"cursor",value:cursor)) }
        return fields
    }
}

public extension APIClient {
    func postComments(_ query: PostCommentQuery) async throws -> PostCommentPage {
        try await request(path:"posts/\(query.post)/comments/page",query:query.parameters)
    }
}

/// The server resolves ancestry after checking visibility. A reply may refer
/// to a sibling on a different page. Never infer its author's name locally.
@MainActor @Observable
public final class PostDiscussion {
    public typealias Reader = (PostCommentQuery) async throws -> PostCommentPage
    private let reader: Reader
    private var post: Int64 = 0
    private var anchor: Int64?
    public private(set) var anchorRoot: Int64?
    public private(set) var total = 0
    public private(set) var expanded = Set<Int64>()
    private struct Batch {
        var rows = [PostCommentRow]()
        var cursor: String?
        var more = true
        var request: UUID?
        var issue: String?
    }
    // The zero key is reserved for the top-level page.
    private var batches = [Int64:Batch]()
    private var generation = UUID()
    private var committed = 0

    public init(reader: @escaping Reader = { try await APIClient.shared.postComments($0) }) {
        self.reader = reader
    }
    public var roots: [PostCommentRow] { rows() }
    public func rows(_ root: Int64 = 0) -> [PostCommentRow] { batches[root]?.rows ?? [] }
    public func loading(_ root: Int64 = 0) -> Bool { batches[root]?.request != nil }
    public func problem(_ root: Int64 = 0) -> String? { batches[root]?.issue }
    public func hasMore(_ root: Int64 = 0) -> Bool { batches[root]?.more == true }
    public func find(_ id: Int64?) -> PostCommentRow? {
        guard let id else { return nil }
        for page in batches.values {
            if let row = page.rows.first(where:{ $0.id == id }) { return row }
        }
        return nil
    }

    public func clear() {
        generation = UUID()
        post = 0
        anchor = nil
        anchorRoot = nil
        total = 0
        committed = 0
        expanded.removeAll()
        batches.removeAll()
    }

    public func refresh(post id: Int64, anchor target: Int64? = nil) async {
        clear()
        guard id > 0 else { return }
        post = id
        anchor = target
        let epoch = generation
        await more()
        guard epoch == generation, !Task.isCancelled, let target,
              let root = anchorRoot, root != target, roots.contains(where:{ $0.id == root }) else { return }
        await open(root)
    }

    public func open(_ root: Int64) async {
        guard root > 0, roots.contains(where:{ $0.id == root && $0.childCount > 0 }) else { return }
        expanded.insert(root)
        if batches[root]?.cursor == nil && batches[root]?.more != false { await more(root) }
    }

    public func close(_ root: Int64) {
        expanded.remove(root)
        batches[root]?.request = nil
    }

    /// Hold separate cursors for each branch. Closing a branch, leaving the
    /// screen or replacing the viewer invalidates only the corresponding read.
    public func more(_ root: Int64 = 0) async {
        guard post > 0, root == 0 || expanded.contains(root), !loading(root),
              batches[root]?.more != false else { return }
        let request = UUID()
        let epoch = generation
        let before = committed
        let query = PostCommentQuery(post:post,root:root == 0 ? nil : root,
                                     anchor:root == 0 || anchorRoot == root ? anchor : nil,
                                     cursor:batches[root]?.cursor)
        batches[root,default:Batch()].request = request
        batches[root]?.issue = nil
        defer { if batches[root]?.request == request { batches[root]?.request = nil } }
        do {
            let page = try await reader(query)
            guard !Task.isCancelled, epoch == generation, batches[root]?.request == request else { return }
            guard page.total >= 0, page.items.count <= 20,
                  !page.hasMore || (page.nextCursor?.isEmpty == false && page.nextCursor != query.cursor),
                  page.items.allSatisfy({ row in
                      row.id == row.comment.id && row.id > 0 && row.comment.postId == post && row.childCount >= 0
                      && (root == 0 ? row.rootId == row.id : row.rootId == root && row.id != root)
                  }) else { throw ToolIssue("评论列表有变化，请刷新后重试") }
            if root == 0 && query.cursor == nil { anchorRoot = page.anchorRootId }
            var ids = Set(batches.values.flatMap { $0.rows.map(\.id) })
            let additions = page.items.filter { ids.insert($0.id).inserted }
            batches[root]?.rows.append(contentsOf:additions)
            batches[root]?.more = page.hasMore
            batches[root]?.cursor = page.hasMore ? page.nextCursor : nil
            // A page already on the wire may predate a confirmed reply.
            if committed == before { total = page.total }
        } catch {
            guard !Task.isCancelled, epoch == generation, batches[root]?.request == request else { return }
            batches[root]?.issue = error.localizedDescription
        }
    }

    /// Display a confirmed receipt immediately, keeping the reader's existing
    /// pages. The next server page may also contain this ID and is deduplicated.
    public func received(_ comment: CommentView, reveal: Bool) {
        guard comment.postId == post, comment.id > 0, find(comment.id) == nil else { return }
        let parent = find(comment.parentId)
        let root = parent?.rootId ?? 0
        let reply = PostCommentRow(id:comment.id, rootId:root == 0 ? comment.id : root,comment:comment,
                                   childCount:0,replyToName:parent?.id == root ? nil : parent?.comment.author.nickname,
                                   missingParent:(comment.parentId ?? 0) > 0 && parent == nil)
        if root > 0, let index = roots.firstIndex(where:{ $0.id == root }) {
            let prior = roots[index]
            batches[0]?.rows[index] = PostCommentRow(id:root,rootId:root,comment:prior.comment,
                childCount:prior.childCount+1,replyToName:prior.replyToName,missingParent:prior.missingParent)
            if prior.childCount == 0 { batches[root] = Batch(more:false) }
            if reveal { expanded.insert(root) }
        }
        batches[root,default:Batch()].rows.append(reply)
        committed += 1
        total += 1
    }
}
