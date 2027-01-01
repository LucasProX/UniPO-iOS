import Foundation
import Observation

public struct ReplyDraft: Codable, Equatable {
    public let post: Int64
    public let text, intent: String
    public let parent: Int64?
    public let modified: Date

    @MainActor public static func entries(_ space: PrivateNotebook.Space, notes: PrivateNotebook) throws -> [PrivateNotebook.Entry<Self>] {
        guard space.owner > 0 else { return [] }
        return try notes.ids(space: space, shelf: .comments).compactMap { id in
            try notes.read(Self.self, space: space, shelf: .comments, id: id)
        }.sorted { $0.value.modified > $1.value.modified }
    }
}

/// Retain an unsent intention, not a copy of the target person's private profile or deleted text.
@MainActor @Observable
public final class PostReplyEditor {
    public private(set) var content = ""
    public private(set) var parent: Int64?
    public private(set) var intent = UUID().uuidString
    public private(set) var issue: String?
    private var space: PrivateNotebook.Space?
    private var post: Int64 = 0
    private var prior: PrivateNotebook.Entry<ReplyDraft>?
    private let storage: PrivateNotebook
    private var suspended = false

    public init(notes: PrivateNotebook? = nil) { storage = notes ?? .shared }

    public var unsavedInput: Bool {
        !content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        (space == nil || issue != nil || prior?.value.intent != intent)
    }

    /// A local save does not send a comment. Keep only identifiers in the
    /// exit prompt so switching people or editing never exposes the old text.
    public struct ExitDraft: Equatable {
        fileprivate let post: Int64
        fileprivate let owner: PrivateNotebook.Space?
        fileprivate let intent: String
        fileprivate let version: UUID?
        public var isSaved: Bool { version != nil }
    }

    public var exitDraft: ExitDraft? {
        guard !suspended, post > 0,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ExitDraft(post: post, owner: space, intent: intent,
                         version: unsavedInput ? nil : prior?.key)
    }

    /// Check the version again at the moment of the decision. Another page
    /// may have replaced the draft while this prompt was on screen.
    public func resolveExit(_ request: ExitDraft, keeping: Bool) -> Bool {
        guard request == exitDraft, !keeping || request.isSaved else { return false }
        if let version = request.version {
            guard let prior, let space, prior.key == version else { return false }
            do {
                if keeping {
                    let saved = try storage.read(ReplyDraft.self, space: space, shelf: .comments, id: prior.id)
                    guard saved?.key == version else {
                        issue = "本机草稿已变更，当前输入仅在此页面保留。"
                        return false
                    }
                } else {
                    try storage.remove(prior, space: space, shelf: .comments)
                }
            } catch {
                issue = "暂时无法核对本机草稿，已保留当前输入。"
                return false
            }
        }
        if !keeping {
            // In particular, a guest draft carried into a login can collide
            // with a different saved draft. Never remove that older entry.
            reset()
            prior = nil
        }
        return true
    }

    public func confirmRedirect(to id:Int64?) -> Bool {
        parent != id && !content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }

    /// An acknowledged request may finish while the thread is concealed. Clear
    /// only the matching intent, independent of whether its row is still visible.
    @discardableResult public func acknowledge(_ receipt:CommentView, intent key:String, parent target:Int64?,
                                               author:Int64, viewer:PrivateNotebook.Space) -> Bool {
        guard !suspended, space == viewer, viewer.owner == author, receipt.author.id == author,
              receipt.id > 0, receipt.postId == post, receipt.parentId == target else { return false }
        if intent == key && self.parent == target { sent(key) }
        return true
    }

    public func bind(post id: Int64, viewer: PrivateNotebook.Space?, recovering: Bool = false) {
        if recovering { suspended = true; return }
        suspended = false
        if post == id && viewer == space { return }
        // Carry text typed by the guest during this same login only. It never reaches disk as guest.
        let guest = space == nil && post == id && viewer != nil && !content.isEmpty
        space = viewer
        post = id
        prior = nil
        issue = nil
        if !guest { reset() }
        guard let viewer else { return }
        do {
            let existing = try ReplyDraft.entries(viewer, notes: storage).first { $0.value.post == id }
            if guest {
                if existing == nil { persist() }
                else { issue = "本机已有一份草稿，当前输入仅在此页面保留。" }
            } else if let existing {
                prior = existing
                parent = existing.value.parent
                content = existing.value.text
                intent = existing.value.intent
            }
        } catch { issue = "暂时无法读取评论草稿，当前输入仅在此页面保留。" }
    }

    public func text(_ value: String) {
        guard value != content, !suspended else { return }
        content = value
        intent = UUID().uuidString
        persist()
    }

    public func reply(to id: Int64?) {
        guard parent != id, !suspended else { return }
        parent = id
        intent = UUID().uuidString
        persist()
    }

    public func sent(_ key: String) {
        guard intent == key, !suspended else { return }
        reset()
        persist()
    }
    private func reset() {
        intent = UUID().uuidString
        parent = nil
        content = ""
    }
    private func persist() {
        guard let space, space.owner > 0, post > 0, issue == nil else { return }
        do {
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let prior { try storage.remove(prior, space: space, shelf: .comments) }
                prior = nil
                return
            }
            if prior == nil, try ReplyDraft.entries(space, notes: storage).contains(where: { $0.value.post == post }) {
                issue = "另一页面已保存草稿，当前输入仅在此页面保留。"
                return
            }
            let row = ReplyDraft(post: post, text: content, intent: intent, parent: parent, modified: Date())
            prior = try storage.save(row, space: space, shelf: .comments, previous: prior)
        } catch { issue = "本机草稿可能已变更或存储不足，本次输入尚未保存。" }
    }
}

public enum CommentThreads {
    public static func group(_ rows: [CommentView], accepted: Int64?) -> [(root: CommentView, replies: [CommentView])] {
        var ids = Set<Int64>()
        let visible = rows.filter { ids.insert($0.id).inserted }
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        var resolved = [Int64: Int64]()
        func root(_ comment: CommentView) -> Int64 {
            var path = Set<Int64>()
            var node = comment
            while resolved[node.id] == nil, path.insert(node.id).inserted,
                  let parent = node.parentId, let next = byID[parent] { node = next }
            let base = resolved[node.id] ?? node.id
            for id in path { resolved[id] = base }
            return base
        }
        var replies = [Int64: [CommentView]]()
        var roots = [CommentView]()
        for item in visible {
            let base = root(item)
            if item.id == base { roots.append(item) }
            else { replies[base, default: []].append(item) }
        }
        if let accepted, let index = roots.firstIndex(where: { $0.id == accepted }) {
            let value = roots.remove(at: index)
            roots.insert(value, at: 0)
        }
        return roots.map { ($0, replies[$0.id] ?? []) }
    }
}
