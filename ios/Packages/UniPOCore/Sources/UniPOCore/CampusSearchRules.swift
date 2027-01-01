import Foundation

/// Only explicit submissions are stored. Replaying a local guide query must
/// never turn it into a public text search simply because the tab changed.
public struct CampusSearchRecord: Codable, Equatable, Identifiable {
    public let text: String
    public let scope: String
    public var id: String { text.precomposedStringWithCompatibilityMapping.lowercased() }

    public init?(text: String, scope: String) {
        guard let value = CampusSearchRules.campusTerm(text),
              ["all", "posts", "users", "guides"].contains(scope),
              !["posts", "users"].contains(scope) || CampusSearchRules.fullText(value) != nil else { return nil }
        self.text = value
        self.scope = scope
    }

    public func recording(in recent: [Self]) -> [Self] {
        [self] + Array(recent.filter { $0.id != id }.prefix(11))
    }

    @MainActor public static func recent(in space: PrivateNotebook.Space, using notebook: PrivateNotebook? = nil) throws -> [Self] {
        let notes = notebook ?? .shared
        guard space.owner > 0, space.school > 0,
              let id = try notes.ids(space: space, shelf: .campusSearch).first,
              let entry = try notes.read([Self].self, space: space, shelf: .campusSearch, id: id) else { return [] }
        var seen = Set<String>()
        return entry.value.prefix(12).filter {
            Self(text: $0.text, scope: $0.scope) == $0 && seen.insert($0.id).inserted
        }
    }

    @MainActor public static func update(in space: PrivateNotebook.Space, using notebook: PrivateNotebook? = nil,
                                         _ modify: ([Self]) -> [Self]) throws -> [Self] {
        guard space.owner > 0, space.school > 0 else { throw CocoaError(.fileWriteNoPermission) }
        let notes = notebook ?? .shared
        let previous = try notes.ids(space: space, shelf: .campusSearch).first.flatMap {
            try notes.read([Self].self, space: space, shelf: .campusSearch, id: $0)
        }
        let next = modify(previous?.value ?? []).reversed().reduce([Self]()) { $1.recording(in: $0) }
        if next.isEmpty { try notes.erase(space: space, shelf: .campusSearch) }
        else { _ = try notes.save(next, space: space, shelf: .campusSearch, previous: previous) }
        return next
    }
}

/// Local matching is independent of the submitted token. A guide question can
/// reach a public search only through its topic, even while the book is loading.
public enum CampusSearchRules {
    public static func publicTerm(_ draft: String, question: GuideQuestion, subject: String?) -> String? {
        let value = (question.hasAnswer ? subject : draft)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    public static func fullText(_ term: String) -> String? {
        let normalized = term.replacingOccurrences(of: "\"", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (2...40).contains(normalized.unicodeScalars.count) else { return nil }
        return normalized
    }

    public static func campusTerm(_ term: String) -> String? {
        let value = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf16.count <= 60,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    public static func matches(_ draft: String, name: String, keywords: String) -> Bool {
        let words = draft.precomposedStringWithCompatibilityMapping.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return false }
        let entry = (name + " " + keywords).precomposedStringWithCompatibilityMapping.lowercased()
        let compact = entry.filter { !$0.isWhitespace }
        return words.allSatisfy { entry.contains($0) || compact.contains($0) }
    }

    public static func examples(alternate: Bool) -> [String] {
        let samples = GuideQuestion.examples
        let positions = alternate ? [0, 3] : [1, 2]
        let selected = positions.compactMap { samples.indices.contains($0) ? samples[$0] : nil }
        return selected.isEmpty ? Array(samples.prefix(2)) : selected
    }
}
