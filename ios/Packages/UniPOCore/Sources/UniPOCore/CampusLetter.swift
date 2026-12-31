import Foundation

public enum LetterStamp: String, Codable, Identifiable, CaseIterable, Sendable {
    case heart = "心意"
    case thanks = "感谢"
    case meet = "相遇"
    case wish = "祝福"

    public var id: String { rawValue }
    public static let topic = "表白墙"
    public var art: String {
        switch self {
        case .heart: return "stamp_heart"
        case .thanks: return "stamp_thanks"
        case .meet: return "stamp_meet"
        case .wish: return "stamp_wish"
        }
    }
    public var prompt: String {
        switch self {
        case .heart: return "有句话，想在这里告诉你…"
        case .thanks: return "那天你做了一件小事，我却记了很久…"
        case .meet: return "故事从一个意外的瞬间开始…"
        case .wish: return "愿你接下来的日子…"
        }
    }

    public static func stamp(in tags: [String]) -> Self {
        tags.dropFirst().first.flatMap(Self.init(rawValue:)) ?? .heart
    }

    public static func heading(for title: String) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "写给读到这里的你" }
        if name.hasPrefix("致") || name.hasPrefix("给") || name.hasPrefix("写给") { return name }
        return "致 " + name
    }

    /// 旧文章只有「表白墙」标签，第一次编辑时才补发邮票，保留其他话题。
    public func tags(replacing tags: [String]) -> [String] {
        var other = tags.filter { $0 != Self.topic && Self(rawValue: $0) == nil }
        other.insert(contentsOf: [Self.topic, rawValue], at: 0)
        return other
    }
}

public enum LetterBox: String, Sendable {
    case recent, mine, saved
    public var title: String {
        switch self {
        case .recent: return LetterStamp.topic
        case .mine: return "我寄出的信"
        case .saved: return "收藏的信"
        }
    }
}

extension PostView {
    public var isLetter: Bool {
        if let lane, !lane.isEmpty { return lane == CampusLane.letter.rawValue }
        return tagList.contains(LetterStamp.topic)
    }
    public var stamp: LetterStamp { .stamp(in: tagList) }
    public var letterHeading: String {
        title.isEmpty || content.hasPrefix(title) ? LetterStamp.heading(for: "") : title
    }
}
