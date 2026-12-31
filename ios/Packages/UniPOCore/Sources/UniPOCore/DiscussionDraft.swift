import Foundation

public struct DiscussionDraft: Codable, Equatable, Sendable {
    public struct Picture: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let bytes: Data
        public var uploaded: Int64?
        public init(bytes: Data) { self.id = UUID(); self.bytes = bytes }
    }

    public var title = ""
    public var body = ""
    public var labelText: String?
    public var replyTo: Int64?
    public var section: Int64?
    public var file: Int64?
    public var pictures: [Picture] = []
    public private(set) var intent = UUID().uuidString
    private var submitted: Snapshot?

    private struct Snapshot: Codable, Equatable, Sendable {
        let title: String
        let body: String
        let labels: [String]?
        let replyTo: Int64?
        let section: Int64?
        let file: Int64?
        let pictures: [Int64]
    }

    public init() {}
    public var empty: Bool { title.isEmpty && body.isEmpty && labelText?.isEmpty != false && file == nil && pictures.isEmpty }
    public var uploaded: [Int64] { pictures.compactMap(\.uploaded) }
    public var wellFormed: Bool {
        let ids = uploaded
        return title.utf16.count <= 100 && body.utf16.count <= 2400 && (labelText?.utf16.count ?? 0) <= 1024 &&
            (replyTo == nil || (replyTo ?? 0) > 0) &&
            pictures.count <= 9 && pictures.allSatisfy { !$0.bytes.isEmpty && $0.bytes.count <= 5 * 1024 * 1024 }
            && Set(ids).count == ids.count && ids.allSatisfy { $0 > 0 }
    }

    /// A changed payload receives its own idempotency key. Unconfirmed submits and process
    /// restarts retain the original key and already-uploaded image identifiers.
    public mutating func prepare() throws {
        guard wellFormed, uploaded.count == pictures.count else { throw CocoaError(.fileWriteUnknown) }
        let snapshot = Snapshot(title: title, body: body, labels: labelText.map(CampusLabels.split),
                                replyTo: replyTo, section: section, file: file, pictures: uploaded)
        if let submitted, submitted != snapshot { intent = UUID().uuidString }
        submitted = snapshot
    }

    public struct Scope: Hashable, Sendable {
        let space: String
        let owner: Int64
        let school: Int64
        public let circle: Int64
        public let parent: Int64

        public init(server: URL, owner: Int64, school: Int64, circle: Int64, parent: Int64? = nil) {
            space = Data(server.absoluteString.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
            self.owner = owner
            self.school = school
            self.circle = circle
            self.parent = parent ?? 0
        }

        func file(in base: URL) -> URL {
            base.appendingPathComponent(space, isDirectory: true)
                .appendingPathComponent("\(owner)-\(school)", isDirectory: true)
                .appendingPathComponent("\(circle)-\(parent).plist")
        }
    }
}

public actor DiscussionStorage {
    public static let shared = DiscussionStorage()
    private let root: URL
    private let fs = FileManager.default

    /// Versions belong to this storage actor. All editors close when the
    /// process ends. Existing binary drafts remain readable without migration.
    public struct Editor: Equatable, Sendable {
        fileprivate let scope: DiscussionDraft.Scope
        fileprivate let initial: UUID
        fileprivate let id = UUID()
    }
    private struct Head {
        let revision = UUID()
        var writer: UUID?
        var sequence = 0
    }
    private var heads: [DiscussionDraft.Scope: Head] = [:]

    private func head(_ scope: DiscussionDraft.Scope) -> Head {
        if let value = heads[scope] { return value }
        let current = Head()
        heads[scope] = current
        return current
    }

    public func begin(_ scope: DiscussionDraft.Scope) throws -> (DiscussionDraft?,Editor) {
        let draft = try read(scope)
        return (draft,Editor(scope:scope,initial:head(scope).revision))
    }

    /// A newer write from this editor supersedes its own queued autosave.
    /// A different editor, explicit deletion or logout ends that authority.
    public func write(_ value: DiscussionDraft, editor: Editor, sequence: Int) throws {
        try Task.checkCancellation()
        guard let current = heads[editor.scope],
              current.revision == editor.initial || current.writer == editor.id else {
            throw ToolIssue("草稿已在其他页面更新或移除，请保留当前文字后重新打开。")
        }
        guard sequence > 0, current.writer != editor.id || sequence > current.sequence else {
            throw CancellationError()
        }
        guard value.wellFormed else { throw ToolIssue("草稿暂时无法保存，请检查文字长度和图片。") }
        try save(value,scope:editor.scope)
        heads[editor.scope] = Head(writer:editor.id,sequence:sequence)
    }

    public func eraseSent(_ value: DiscussionDraft, editor: Editor) throws {
        guard heads[editor.scope]?.writer == editor.id, try read(editor.scope) == value else { return }
        try erase(editor.scope)
    }

    public func erase(_ scope: DiscussionDraft.Scope, revision: UUID) throws {
        guard heads[scope]?.revision == revision else { throw ToolIssue("草稿已更新，请刷新后再删除。") }
        try erase(scope)
    }

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniPO-DiscussionDrafts", isDirectory: true)
    }

    public func save(_ draft: DiscussionDraft, scope: DiscussionDraft.Scope) throws {
        try Task.checkCancellation()
        guard draft.wellFormed else { throw CocoaError(.fileWriteUnknown) }
        if draft.empty { try erase(scope); return }
        let file = scope.file(in: root)
        var folder = file.deletingLastPathComponent()
        try fs.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        #endif
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(draft)
        try Task.checkCancellation()
        #if canImport(Darwin)
        try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: file, options: [.atomic])
        #endif
        heads[scope] = Head()
    }

    public struct Summary: Identifiable, Sendable {
        public let id: DiscussionDraft.Scope
        public let revision: UUID
        public let title, detail: String
        public let images: Int
        public let hasFile: Bool
    }

    public func pending(server: URL, owner: Int64, school: Int64) throws -> [Summary] {
        let rootScope = DiscussionDraft.Scope(server: server, owner: owner, school: school, circle: 0)
        let folder = rootScope.file(in: root).deletingLastPathComponent()
        guard fs.fileExists(atPath: folder.path) else { return [] }
        let files = try fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        var result: [Summary] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "plist" {
            try Task.checkCancellation()
            let props = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard props.isRegularFile == true, props.isSymbolicLink != true else { continue }
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, let circle = Int64(parts[0]), circle > 0, let parent = Int64(parts[1]), parent >= 0,
                  file.lastPathComponent == "\(circle)-\(parent).plist" else { continue }
            let scope = DiscussionDraft.Scope(server:server, owner:owner, school:school, circle:circle, parent:parent)
            guard let row = try read(scope), !row.empty else { continue }
            let label = row.title.isEmpty ? (parent > 0 ? "未发出的回复" : "未命名话题") : row.title
            result.append(.init(id:scope,revision:head(scope).revision,title:label,detail:String(row.body.prefix(96)),
                                images:row.pictures.count, hasFile:row.file != nil))
        }
        return result
    }

    public func read(_ scope: DiscussionDraft.Scope) throws -> DiscussionDraft? {
        let file = scope.file(in: root)
        guard fs.fileExists(atPath: file.path) else { return nil }
        let value = try PropertyListDecoder().decode(DiscussionDraft.self, from: Data(contentsOf: file))
        guard value.wellFormed else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    public func erase(_ scope: DiscussionDraft.Scope) throws {
        let file = scope.file(in: root)
        if fs.fileExists(atPath: file.path) { try fs.removeItem(at: file) }
        heads.removeValue(forKey:scope)
    }
}

public extension DiscussionStorage {
    func eraseAccount(server: URL, owner: Int64) throws {
        guard owner > 0 else { return }
        let sample = DiscussionDraft.Scope(server:server,owner:owner,school:1,circle:1)
        heads = heads.filter { $0.key.owner != owner || $0.key.space != sample.space }
        let base = sample.file(in:root).deletingLastPathComponent().deletingLastPathComponent()
        guard fs.fileExists(atPath:base.path) else { return }
        for name in try fs.contentsOfDirectory(atPath:base.path) where name.hasPrefix("\(owner)-") {
            let parts = name.split(separator:"-",omittingEmptySubsequences:false)
            guard parts.count == 2, let school = Int64(parts[1]), school > 0, name == "\(owner)-\(school)" else { continue }
            let dir = base.appendingPathComponent(name,isDirectory:true)
            let values = try dir.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            try fs.removeItem(at:dir)
        }
    }
}
