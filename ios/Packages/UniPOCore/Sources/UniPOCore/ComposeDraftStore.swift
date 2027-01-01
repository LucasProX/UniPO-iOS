import Foundation

public enum ComposeBoard: String, CaseIterable, Sendable {
    case school, college, major

    public var title: String {
        switch self { case .school: return "全校"; case .college: return "学院"; case .major: return "专业" }
    }
    public func target(_ profile: UserProfile?) -> Int64? {
        guard let profile, let school = profile.schoolId, school > 0 else { return nil }
        let value: Int64?
        switch self {
        case .school: value = school
        case .college: value = profile.collegeId
        case .major: value = profile.majorId
        }
        return value.flatMap { $0 > 0 ? $0 : nil }
    }
    public func name(_ profile: UserProfile?) -> String {
        switch self {
        case .school: return "校园墙"
        case .college: return profile?.college?.isEmpty == false ? profile?.college ?? title : "我的学院"
        case .major: return profile?.major?.isEmpty == false ? profile?.major ?? title : "我的专业"
        }
    }
    /// A first-post button has a concrete destination. It must not adopt the
    /// general publish menu's draft, even if both happen to use the daily lane.
    public func firstPostScope(_ profile: UserProfile?, lane: CampusLane) -> String {
        let topic = lane == .all ? CampusLane.daily : lane
        return "\(profile?.schoolId ?? 0).first.\(rawValue).\(target(profile) ?? 0).\(topic.rawValue)"
    }
    public func destination(_ profile: UserProfile?) -> PostDestination? {
        guard let school = profile?.schoolId, let scope = target(profile) else { return nil }
        return PostDestination(schoolId: school, scopeId: scope)
    }
}

public struct PostDestination: Equatable, Sendable {
    public let schoolId, scopeId: Int64
    var body: [String:Int64] { ["schoolId":schoolId, "scopeId":scopeId] }
}

/// F14：发帖草稿，在每个发帖入口保存最近一份，按账号和 API 环境隔离。
///
/// 存在本机（UserDefaults），图片是已经上传好的地址。读取时账号不对就丢掉，不会把别人的草稿给新登录的人看；
/// 退出登录时清空所有入口。编辑已发布的帖子不覆盖新帖草稿。
public struct ComposeDraft: Codable, Equatable {
    public var board: String
    public var title: String
    public var content: String
    public var tags: [String]
    public var images: [String]
    public var linkKind: String?
    public var linkID: Int64?
    public var linkTitle: String?
    public var submissionKey: String? = nil
    public var wall: WallInput?
    public var attachmentUrl: String?
    public var labelText: String?
    public var boardTarget: Int64?
    public var anonymous: Bool? = nil

    public init(board: String, title: String, content: String, tags: [String], images: [String], link: PostLink?, wall: WallInput? = nil, attachmentUrl: String? = nil, labelText: String? = nil) {
        self.labelText = labelText
        self.wall = wall
        self.attachmentUrl = attachmentUrl
        self.board = board
        self.title = title
        self.content = content
        self.tags = tags
        self.images = images
        switch link {
        case .activity(let ref): linkKind = "activity"; linkID = ref.id; linkTitle = ref.title
        case .task(let ref): linkKind = "task"; linkID = ref.id; linkTitle = ref.title
        case nil: linkKind = nil; linkID = nil; linkTitle = nil
        }
    }

    public var link: PostLink? {
        guard let linkID, let linkTitle else { return nil }
        let ref = PostLinkRef(id: linkID, title: linkTitle)
        switch linkKind {
        case "activity": return .activity(ref)
        case "task": return .task(ref)
        default: return nil
        }
    }

    /// 什么都没写（只选了板块）不算草稿。
    public var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && labelText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
            && tags.isEmpty && images.isEmpty && link == nil && wall == nil && attachmentUrl?.isEmpty != false
    }
}

public final class ComposeDraftStore {
    public static let shared = ComposeDraftStore()

    private struct Stored: Codable {
        let owner: Int64
        let environment: String
        let draft: ComposeDraft
        var version: UUID? = nil
    }

    private let defaults: UserDefaults
    private let key: String
    private let environment: String

    public init(defaults: UserDefaults = .standard, key: String = "unipo.compose.draft",
                environment: String = AppConfig.apiBaseURL.absoluteString) {
        self.defaults = defaults
        self.key = key
        self.environment = environment
    }

    private func storageKey(_ scope: String) -> String { scope.isEmpty ? key : key + ".context." + scope }

    public func load(owner: Int64, scope: String = "") -> ComposeDraft? {
        let key = storageKey(scope)
        guard let data = defaults.data(forKey: key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        guard stored.owner == owner, stored.environment == environment else {
            clear()
            return nil
        }
        return stored.draft
    }

    /// 空草稿等于清空。
    public func save(_ draft: ComposeDraft, owner: Int64, scope: String = "") {
        let key = storageKey(scope)
        guard !draft.isEmpty else { defaults.removeObject(forKey: key); return }
        guard let data = try? JSONEncoder().encode(Stored(owner: owner, environment: environment, draft: draft,version:UUID())) else { return }
        defaults.set(data, forKey: key)
    }

    /// An opaque revision also covers pre-version drafts. Failed comparisons
    /// never run load(owner:), whose legacy account switch policy clears drafts.
    public struct Revision: Hashable {
        fileprivate let name, environment: String
        fileprivate let owner: Int64
        fileprivate let bytes: Data
    }

    /// A tap in the draft box selects both an entry and the exact content shown there.
    public struct Selection {
        public let scope: String
        public let revision: Revision

        public init(scope: String, revision: Revision) {
            self.scope = scope
            self.revision = revision
        }
    }

    public struct Opening {
        public let scope: String
        public let saved: (ComposeDraft, Revision)?
        public let preservedDifferentDraft: Bool
    }

    /// Explicit selection never falls back to a blank or to a newer draft in the same slot.
    @MainActor public func open(_ selection: Selection, owner: Int64, school: Int64) throws -> Opening {
        guard let saved = try snapshot(owner: owner, school: school, scope: selection.scope),
              saved.1 == selection.revision else {
            throw ToolIssue("这份草稿已变化或已移除，请返回草稿箱重新查看。")
        }
        return Opening(scope: selection.scope, saved: saved, preservedDifferentDraft: false)
    }

    /// Older versions could save a regular PO in the letter slot, or a school post
    /// in a first-post slot for another board. Never convert or move that content.
    /// General PO entries still support a board deliberately chosen by the author.
    @MainActor public func openEntry(owner: Int64, school: Int64, scope: String, firstBoard: ComposeBoard?,
                                     target: Int64?, letter: Bool) throws -> Opening {
        func compatible(_ value: ComposeDraft) -> Bool {
            guard let board = ComposeBoard(rawValue: value.board),
                  value.tags.contains(LetterStamp.topic) == letter else { return false }
            if letter && board != .school { return false }
            if board == .school, let previous = value.boardTarget, previous != school { return false }
            if let firstBoard {
                guard firstBoard == board else { return false }
                // A missing target on an older college/major draft is confirmed in the editor.
                if let previous = value.boardTarget, previous != target { return false }
            }
            return true
        }
        let primary = try snapshot(owner: owner, school: school, scope: scope)
        if let primary, compatible(primary.0) {
            return Opening(scope: scope, saved: primary, preservedDifferentDraft: false)
        }
        // A stable alternate survives both reopening the composer and removal of
        // the mismatched item in the draft box. It cannot collide with Base64 fields.
        let alternate = scope + (letter ? ".new-letter" : ".new-post")
        let saved = try snapshot(owner: owner, school: school, scope: alternate)
        if let saved, !compatible(saved.0) {
            throw ToolIssue("这个入口有不同类型的旧稿，请在草稿箱中核对或另存一份。")
        }
        let useAlternate = primary != nil || saved != nil
        return Opening(scope: useAlternate ? alternate : scope, saved: saved,
                       preservedDifferentDraft: primary != nil)
    }

    /// Before school-specific drafts the app kept a single key. Never call
    /// load(owner:) just to check its presence: that API can clear other keys.
    /// The draft list shows no unscoped title, text or image before confirmation.
    @MainActor public func legacy(owner:Int64) -> (revision:Revision,board:ComposeBoard?)? {
        guard owner > 0, let data = defaults.data(forKey:key),
              let row = try? JSONDecoder().decode(Stored.self,from:data), row.owner == owner,
              row.environment == environment, !row.draft.isEmpty else { return nil }
        return (Revision(name:key,environment:environment,owner:owner,bytes:data),
                ComposeBoard(rawValue:row.draft.board))
    }

    private func original(owner:Int64,revision:Revision) throws -> ComposeDraft {
        guard owner > 0, owner == revision.owner, revision.name == key,
              revision.environment == environment, defaults.data(forKey:key) == revision.bytes,
              let row = try? JSONDecoder().decode(Stored.self,from:revision.bytes),
              row.owner == owner, row.environment == environment, !row.draft.isEmpty else {
            throw ToolIssue("这份草稿已变化，请返回草稿箱重新查看。")
        }
        return row.draft
    }

    @MainActor public func removeLegacy(owner:Int64,revision:Revision) throws {
        _ = try original(owner:owner,revision:revision)
        defaults.removeObject(forKey:key)
    }

    /// Import to a fresh key, never over the current board's draft. Only
    /// consume the old bytes after reading back the exact new revision.
    @MainActor public func recoverLegacy(revision:Revision,profile:UserProfile,
                                          school:Int64,board:ComposeBoard,target:Int64) throws -> String {
        try recoverLegacySelection(revision:revision,profile:profile,school:school,board:board,target:target).scope
    }

    @MainActor public func recoverLegacySelection(revision:Revision,profile:UserProfile,
                                                   school:Int64,board:ComposeBoard,target:Int64) throws -> Selection {
        guard school > 0, profile.schoolId == school, board.target(profile) == target else {
            throw ToolIssue("学校或发布范围有变化，请重新核对。")
        }
        var old = try original(owner:profile.id,revision:revision)
        // The original single-slot editor only had free-form tags, even on
        // drafts linked to a task or activity. Never infer a letter or a wall
        // form from a word the author typed. Leave structured drafts intact.
        if !old.tags.isEmpty, old.labelText == nil, old.wall == nil, old.attachmentUrl == nil,
           old.boardTarget == nil, old.submissionKey == nil {
            old.labelText = old.tags.joined(separator:" ")
            old.tags = [CampusLane.daily.title]
        }
        let (scope,saved) = try copy(old,owner:profile.id,school:school,board:board,target:target)
        guard try snapshot(owner:profile.id,school:school,scope:scope)?.1 == saved else {
            throw ToolIssue("未能核对新草稿，旧稿仍然保留。")
        }
        try removeLegacy(owner:profile.id,revision:revision)
        return Selection(scope:scope,revision:saved)
    }

    @MainActor public func snapshot(owner:Int64,school:Int64,scope:String) throws -> (ComposeDraft,Revision)? {
        guard owner > 0, school > 0, scope.hasPrefix("\(school).") else { throw ToolIssue("请核对起草学校") }
        let name = storageKey(scope)
        guard let bytes = defaults.data(forKey:name) else { return nil }
        guard let stored = try? JSONDecoder().decode(Stored.self,from:bytes),
              stored.owner == owner, stored.environment == environment else {
            throw ToolIssue("原稿暂时无法读取，请另存一份。")
        }
        return (stored.draft, Revision(name:name,environment:environment,owner:owner,bytes:bytes))
    }

    /// Only the editor that still holds the displayed revision can change the
    /// draft. In particular a delayed publication ACK may only remove its own copy.
    @discardableResult @MainActor public func replace(_ value:ComposeDraft?,owner:Int64,school:Int64,scope:String,
                                                      previous:Revision?) throws -> Revision? {
        let active = try snapshot(owner:owner,school:school,scope:scope)
        guard active?.1 == previous else { throw ToolIssue("另一页面已修改草稿，已保留原稿。可以将当前内容另存一份。") }
        let name = storageKey(scope)
        guard let value, !value.isEmpty else { defaults.removeObject(forKey:name); return nil }
        if active?.0 == value { return previous }
        let bytes = try JSONEncoder().encode(Stored(owner:owner,environment:environment,draft:value,version:UUID()))
        defaults.set(bytes,forKey:name)
        return Revision(name:name,environment:environment,owner:owner,bytes:bytes)
    }

    @MainActor public func copy(_ draft:ComposeDraft,owner:Int64,school:Int64,board:ComposeBoard,target:Int64?) throws -> (String,Revision) {
        var value = draft
        value.board = board.rawValue
        value.boardTarget = target
        value.submissionKey = nil
        let scope = "\(school).copy.\(UUID().uuidString)"
        guard let revision = try replace(value,owner:owner,school:school,scope:scope,previous:nil) else {
            throw ToolIssue("草稿没有内容")
        }
        return (scope,revision)
    }

    public struct Summary: Identifiable {
        public let id: String
        public let revision: Revision
        public let board: ComposeBoard?
        public let title: String
        public let detail: String
        public let images: Int
    }

    /// Scope already includes school, entry type, prefilled title and tags.
    /// Enumerating local drafts must never discard another owner's content.
    public func entries(owner: Int64, school: Int64) -> [Summary] {
        let prefix = key + ".context."
        return defaults.dictionaryRepresentation().keys.sorted().compactMap { name in
            guard name.hasPrefix(prefix + String(school) + "."),
                  let bytes = defaults.data(forKey: name),
                  let row = try? JSONDecoder().decode(Stored.self, from:bytes),
                  row.owner == owner, row.environment == environment, !row.draft.isEmpty else { return nil }
            let item = row.draft
            let title = item.title.isEmpty ? (item.tags.first ?? "未命名帖子") : item.title
            return Summary(id:String(name.dropFirst(prefix.count)),revision:Revision(name:name,environment:environment,owner:owner,bytes:bytes),
                           board:ComposeBoard(rawValue:item.board), title:title,
                           detail:String(item.content.prefix(96)), images:item.images.count)
        }
    }

    public func clear(scope: String) {
        defaults.removeObject(forKey: storageKey(scope))
    }

    public func clear() {
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(key + ".context.") {
            defaults.removeObject(forKey: name)
        }
        defaults.removeObject(forKey: key)
    }
}
