import Foundation

/// Owned application data. IDs used for paths are local UUIDs, never user input.
/// Multiple screens may be alive in different navigation stacks.
@MainActor
public final class PrivateNotebook {
    public static let shared = PrivateNotebook()
    public struct Space: Equatable, Codable, Sendable {
        let server: String
        public let owner, school: Int64
        public init(owner: Int64, school: Int64 = 0, server: URL = AppConfig.apiBaseURL) {
            self.owner = owner
            self.school = school
            self.server = Data(server.absoluteString.utf8).base64EncodedString().replacingOccurrences(of:"/", with:"_")
        }
    }
    public enum Shelf: String {
        case messages, comments, tools, dates, experiences, groups, guideChecks, visits, publications
        case campusSearch, dutyLetters
    }
    private let folder: URL
    private let fs = FileManager.default
    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniPO-Local",isDirectory:true)
    }
    private func base(_ space: Space) -> URL {
        folder.appendingPathComponent(space.server,isDirectory:true)
            .appendingPathComponent(String(space.owner),isDirectory:true)
    }
    private func root(_ space: Space, _ shelf: Shelf) -> URL {
        base(space).appendingPathComponent(String(space.school),isDirectory:true)
            .appendingPathComponent(shelf.rawValue,isDirectory:true)
    }
    private func file(_ space: Space, _ shelf: Shelf, _ id: UUID) -> URL {
        root(space,shelf).appendingPathComponent(id.uuidString + ".plist")
    }
    private struct Envelope<T: Codable>: Codable {
        let id: UUID
        let space: Space
        let value: T
        let key: UUID
    }
    public struct Entry<T: Codable>: Identifiable {
        public let id: UUID
        public let key: UUID
        public let value: T
    }
    public func read<T: Codable>(_ type: T.Type, space: Space, shelf: Shelf, id: UUID) throws -> Entry<T>? {
        let path = file(space,shelf,id)
        if !fs.fileExists(atPath:path.path) { return nil }
        let attrs = try path.resourceValues(forKeys:[.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
              let size = attrs.fileSize, size <= 512 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let row = try PropertyListDecoder().decode(Envelope<T>.self,from:Data(contentsOf:path))
        guard row.id == id, row.space == space else { throw CocoaError(.fileReadCorruptFile) }
        return Entry(id:id,key:row.key,value:row.value)
    }
    public func ids(space: Space, shelf: Shelf) throws -> [UUID] {
        let dir = root(space,shelf)
        guard fs.fileExists(atPath:dir.path) else { return [] }
        return try fs.contentsOfDirectory(atPath:dir.path).compactMap { name in
            guard name.hasSuffix(".plist"), let id = UUID(uuidString:String(name.dropLast(6))),
                  name == id.uuidString + ".plist" else { return nil }
            return id
        }
    }
    public func save<T: Codable>(_ row: T, space: Space, shelf: Shelf, previous: Entry<T>? = nil) throws -> Entry<T> {
        guard ![Shelf.visits, .publications, .campusSearch, .dutyLetters].contains(shelf) ||
              space.owner > 0 && space.school > 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard space.owner >= 0, space.school >= 0, (shelf != .groups && shelf != .messages && shelf != .comments && shelf != .experiences && shelf != .guideChecks) || space.owner > 0 else { throw CocoaError(.fileWriteNoPermission) }
        let id = previous?.id ?? UUID()
        if let previous {
            guard try read(T.self,space:space,shelf:shelf,id:id)?.key == previous.key else { throw CocoaError(.fileWriteFileExists) }
        } else {
            guard try ids(space:space,shelf:shelf).count < (shelf == .messages ? 100 : 60) else { throw CocoaError(.fileWriteOutOfSpace) }
        }
        let path = file(space,shelf,id)
        var directory = path.deletingLastPathComponent()
        try fs.createDirectory(at:directory,withIntermediateDirectories:true)
        let key = UUID()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Envelope(id:id,space:space,value:row,key:key))
        guard data.count <= 512 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to:path,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:path,options:.atomic)
        #endif
        return Entry(id:id,key:key,value:row)
    }
    public func remove<T: Codable>(_ row: Entry<T>, space: Space, shelf: Shelf) throws {
        guard let stored = try read(T.self,space:space,shelf:shelf,id:row.id) else { return }
        guard stored.key == row.key else { throw CocoaError(.fileWriteFileExists) }
        try fs.removeItem(at:file(space,shelf,row.id))
    }
    public func erase(space: Space, shelf: Shelf) throws {
        let path = root(space,shelf)
        if fs.fileExists(atPath:path.path) { try fs.removeItem(at:path) }
    }
    public func eraseAccount(owner: Int64, server: URL = AppConfig.apiBaseURL) throws {
        guard owner > 0 else { throw CocoaError(.fileWriteNoPermission) }
        let dir = base(Space(owner:owner,server:server))
        if fs.fileExists(atPath:dir.path) { try fs.removeItem(at:dir) }
    }
}

public struct DialogDraft: Codable, Equatable {
    public let conversation: Int64
    public let peerUID, peer, text: String
    public let source: MessageSource?
    public let modified: Date
    public let intent: String
    public var hadAttachment: Bool?
    public var replyToId: Int64?

    /// The original listing stays in the notebook for cancelling a reply.
    /// Only the parent message supplies a reply's source when actually sending.
    public var isReply: Bool { (replyToId ?? 0) > 0 }
    public var visibleSource: MessageSource? { isReply ? nil : source }
    public func belongs(to thread: ConversationView) -> Bool {
        conversation == thread.id && peerUID == thread.peer.uid
    }

    @MainActor public static func list(_ space: PrivateNotebook.Space, in notes: PrivateNotebook) throws -> [PrivateNotebook.Entry<DialogDraft>] {
        guard space.owner > 0 else { return [] }
        let ids = try notes.ids(space: space, shelf: .messages)
        return ids.compactMap { id in
            try? notes.read(Self.self,space:space,shelf:.messages,id:id)
        }.sorted { $0.value.modified > $1.value.modified }
    }
}
