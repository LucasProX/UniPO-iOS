import Foundation

public enum StorySelection: String, CaseIterable, Identifiable {
    case all, experience, open, solved, questions, saved, mine
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "全部"
        case .experience: return "经验"
        case .open: return "待解答"
        case .solved: return "已解决"
        case .questions: return "所有提问"
        case .saved: return "我收藏的"
        case .mine: return "我发布的"
        }
    }
    public func query(sameMajor: Bool, year: Int?, cursor: String?) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "sameMajor", value: sameMajor ? "true" : "false"),
                 URLQueryItem(name: "mode", value: rawValue)]
        if let year, (1...4).contains(year) { q.append(URLQueryItem(name: "year", value: String(year))) }
        if let cursor { q.append(URLQueryItem(name: "cursor", value: cursor)) }
        return q
    }
}

public struct StoryDraft: Codable, Equatable {
    public typealias Row = PrivateNotebook.Entry<StoryDraft>
    public let topic: String
    public let question: Bool
    public var title = ""
    public var content = ""
    public var obstacle = ""
    public var result = ""
    public var audience = ""
    public var year: Int
    public var happened: Date
    public private(set) var modified: Date
    public private(set) var intent = UUID()

    public init(topic: String, question: Bool, year: Int, now: Date = .now) {
        self.topic = topic
        self.question = question
        self.year = Self.selectableYear(year)
        self.happened = now
        self.modified = now
    }
    public static func selectableYear(_ value: Int?) -> Int {
        guard let value, (1...4).contains(value) else { return 0 }
        return value
    }

    public var hasText: Bool {
        ![title, content, obstacle, result, audience].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    public var postText: String {
        if question { return content.trimmingCharacters(in: .whitespacesAndNewlines) }
        return [("行动", content), ("卡点", obstacle), ("结果", result), ("适合谁", audience)]
            .compactMap { label, value -> String? in
                let line = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return line.isEmpty ? nil : "\(label) · \(line)"
            }.joined(separator: "\n")
    }
    public var canPost: Bool {
        (1...4).contains(year) && title.utf16.count <= 100 && postText.utf16.count <= 4000 &&
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Stable for replay after a timeout. Changes to submitted text or its context require a new request.
    public func prepared(after previous: Self?, now: Date = .now) -> Self {
        guard let prior = previous else { return self }
        var next = self
        next.modified = now
        next.intent = prior.topic == topic && prior.question == question && prior.year == year &&
            prior.title == title && prior.postText == postText && (question || prior.happened == happened)
            ? prior.intent : UUID()
        return next
    }

    @MainActor public static func entries(_ space: PrivateNotebook.Space, notes: PrivateNotebook) throws -> [Row] {
        guard space.owner > 0, space.school > 0 else { return [] }
        return try notes.ids(space: space, shelf: .experiences).compactMap { id in
            try notes.read(Self.self, space: space, shelf: .experiences, id: id)
        }.sorted { $0.value.modified > $1.value.modified }
    }

    @MainActor public func persist(space: PrivateNotebook.Space, notes: PrivateNotebook, previous: Row?) throws -> Row? {
        guard space.school > 0, space.owner > 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard hasText else {
            if let previous { try notes.remove(previous,space:space,shelf:.experiences) }
            return nil
        }
        if let previous {
            guard previous.value.topic == topic, previous.value.question == question else { throw CocoaError(.fileWriteUnknown) }
        } else if try Self.entries(space,notes: notes).contains(where: { $0.value.topic == topic && $0.value.question == question }) {
            throw CocoaError(.fileWriteFileExists)
        }
        return try notes.save(prepared(after:previous?.value), space:space, shelf:.experiences, previous:previous)
    }
}
