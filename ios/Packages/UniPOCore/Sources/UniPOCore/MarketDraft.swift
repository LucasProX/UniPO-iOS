import Foundation

public struct MarketDraft: Codable, Equatable, Sendable {
    public struct ImageSlot: Codable, Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var uploaded: Int64?
        public var jpeg: Data?

        public init(uploaded: Int64? = nil, jpeg: Data? = nil) {
            self.uploaded = uploaded
            self.jpeg = jpeg
        }
    }

    public var title = ""
    public var detail = ""
    public var category = MarketItem.categories[0]
    public var condition = MarketItem.conditions[1]
    public var handover = MarketItem.handovers[0]
    public var location = ""
    public var price = ""
    public var original = ""
    public var images: [ImageSlot] = []
    public var key = UUID().uuidString
    fileprivate var fileRevision: UUID?
    public var version: String { fileRevision?.uuidString ?? "legacy-" + key }

    public init(_ item: MarketItem?) {
        guard let item else { return }
        title = item.title
        detail = item.description
        category = item.category
        condition = item.condition
        handover = item.handover
        location = item.location
        price = CampusMoney.amount(item.priceCents)
        original = item.originalPriceCents.map(CampusMoney.amount) ?? ""
        images = item.photos.map { ImageSlot(uploaded: $0.id) }
    }

    public func unchanged(from item: MarketItem) -> Bool {
        title.strip == item.title && detail.strip == item.description && location.strip == item.location &&
        category == item.category && condition == item.condition && handover == item.handover &&
        CampusMoney.cents(price) == item.priceCents && CampusMoney.cents(original) == item.originalPriceCents &&
        images.count == item.photos.count && images.compactMap(\.uploaded) == item.photos.map(\.id)
    }

    /// New listings have no address field. Keep a previous editor's value visible
    /// until the seller removes it. Older API versions still require a campus label.
    public var publishedLocation: String { location.strip.isEmpty ? "校内" : location.strip }
    public var hasPreviousLocation: Bool { publishedLocation != "校内" }

    public var warning: String? {
        if images.isEmpty || images.count > 9 { return "请选择一到九张实物照片" }
        if title.strip.isEmpty || title.utf16.count > 80 { return "用 80 字以内的标题介绍物品" }
        if detail.strip.isEmpty || detail.utf16.count > 1800 { return "请填写使用情况、配件或瑕疵，最多 1800 字" }
        if publishedLocation.utf16.count > 80 { return "上次填写的地点过长，请移除后再发布" }
        if CampusMoney.cents(price) == nil || (!original.isEmpty && CampusMoney.cents(original) == nil) {
            return "请输入有效价格，最多两位小数，不超过 100000 元"
        }
        return nil
    }
}

private extension String {
    var strip: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Serialized access to the existing per-server / per-account / per-school
/// plist. Local file revisions and service idempotency keys are independent.
public actor MarketDraftStore {
    public static let shared = MarketDraftStore()
    private let root: URL
    private let fs = FileManager.default

    init(folder: URL? = nil) {
        root = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UniPO-SaleDrafts", isDirectory: true)
    }

    func file(_ space: PrivateNotebook.Space) throws -> URL {
        guard space.owner > 0, space.school > 0 else { throw CocoaError(.fileWriteNoPermission) }
        return root.appendingPathComponent("\(space.server)-\(space.owner)-\(space.school).plist")
    }

    public func read(_ space: PrivateNotebook.Space) throws -> MarketDraft? {
        let url = try file(space)
        guard fs.fileExists(atPath: url.path) else { return nil }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
        let row = try PropertyListDecoder().decode(MarketDraft.self, from: Data(contentsOf: url))
        guard row.images.count <= 9, !row.key.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return row
    }

    public func save(_ draft: MarketDraft, in space: PrivateNotebook.Space, previous: String?) throws -> MarketDraft {
        let current = try read(space)
        guard current?.version == previous else { throw CocoaError(.fileWriteFileExists) }
        guard draft.images.count <= 9, !draft.key.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        var next = draft
        // A timeout may have committed the prior listing. Reuse its request key
        // only for an unchanged retry, including across an app restart.
        if let current, current.key == next.key, current != next { next.key = UUID().uuidString }
        next.fileRevision = UUID()
        let url = try file(space)
        try fs.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(next)
        try Task.checkCancellation()
        #if os(iOS)
        var folder = root
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
        return next
    }

    public func remove(_ space: PrivateNotebook.Space, version: String) throws {
        guard let stored = try read(space) else { return }
        guard stored.version == version else { throw CocoaError(.fileWriteFileExists) }
        try fs.removeItem(at: file(space))
    }

    public func erase(owner: Int64, server: URL = AppConfig.apiBaseURL) {
        let prefix = "\(PrivateNotebook.Space(owner: owner, server: server).server)-\(owner)-"
        guard owner > 0, let names = try? fs.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(".plist") {
            guard let school = Int64(name.dropFirst(prefix.count).dropLast(6)), school > 0 else { continue }
            try? fs.removeItem(at: file(.init(owner: owner, school: school, server: server)))
        }
    }
}
