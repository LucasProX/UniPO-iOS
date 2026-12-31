import Foundation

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
