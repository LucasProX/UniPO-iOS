import Foundation

public extension CampusLink {
    var attachmentURL: String? {
        switch self {
        case .resource(let circle, let file):
            return circle > 0 && file > 0 ? "unipo://circle/\(circle)/file/\(file)" : nil
        case .market, .entry, .post, .channel, .discussion, .guide, .practice:
            guard let path = sharePath, let url = URL(string: "unipo://" + path),
                  CampusLink(url: url) == self else { return nil }
            return url.absoluteString
        default: return nil
        }
    }
}

public struct CampusAttachment: Hashable, Codable {
    public let kind, title: String
    public let url, detail, state, coverUrl: String?
    public let priceCents: Int?
    public private(set) var fileName: String?
    public private(set) var excerpt: String?
    public private(set) var wall: WallCard? = nil
    public private(set) var images: [String]? = nil
    public var itemNotice: WallCard? {
        guard kind == "POST", state != "UNAVAILABLE", state != "JOIN", case .post? = target,
              let wall, wall.isItem else { return nil }
        return wall
    }
    public var target: CampusLink? {
        guard kind != "UNAVAILABLE", let url, let raw = URL(string: url),
              let value = CampusLink(url: raw), value.attachmentURL == url else { return nil }
        return value
    }
    public var privateCircle: Bool { kind == "TOPIC" || kind == "FILE" }
    /// A circle invitation may stand in for a private file or discussion.
    /// It is still navigable but must never replace the underlying reference.
    public var editPreviewURL: String? {
        guard state != "JOIN", state != "UNAVAILABLE" else { return nil }
        return target?.attachmentURL
    }
    /// Editing text leaves the authoritative reference intact, including when
    /// preview access changes. Only an explicit removal serializes as "".
    public static func editValue(changed: Bool, selection: String?) -> String? {
        changed ? selection ?? "" : nil
    }
    public var requiresPreviewRefresh: Bool { privateCircle || kind == "POST" || kind == "POLL" }

    /// The free-form display title is never evidence of the actual file type.
    public var resourceName: String? {
        guard kind == "FILE", state != "JOIN", state != "UNAVAILABLE", case .resource? = target,
              let name = fileName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !name.contains("/"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return name
    }
    public var resourceType: String? {
        guard let resourceName else { return nil }
        let suffix = (resourceName as NSString).pathExtension.lowercased()
        return ["pdf", "md", "txt"].contains(suffix) ? suffix.uppercased() : nil
    }
    public var quotedText: String? {
        guard kind == "POST", state != "JOIN", state != "UNAVAILABLE", case .post? = target,
              let value = excerpt?.trimmingCharacters(in:.whitespacesAndNewlines),
              !value.isEmpty, value != title else { return nil }
        return value
    }

    /// Public campus cards use the category and the optional short summary
    /// independently. Older servers only sent the category and state.
    public var entryCategory: String? {
        guard case .entry? = target, state != "UNAVAILABLE", state != "JOIN",
              let value = Self.singleLine(detail), value != Self.singleLine(title), value != label else { return nil }
        switch kind {
        case "POLL": return value == "投票" || value == "已结束" ? nil : value
        case "PLACE": return value == "地图" ? nil : value
        case "DISH": return value == "食堂" ? nil : value
        case "CAT": return value
        default: return nil
        }
    }

    public var entrySummary: String? {
        guard case .entry? = target else { return nil }
        if kind == "POLL", state == "CLOSED" { return "已结束" }
        guard let summary = Self.singleLine(excerpt), summary != Self.singleLine(title),
              summary != Self.singleLine(detail), summary != label else { return nil }
        switch kind {
        case "PLACE", "DISH":
            guard state == nil || state == "" || state == "LIVE" else { return nil }
            return summary
        case "POLL":
            // The summary has no year. Validate the display text only; a
            // device clock cannot decide when to expose results.
            guard state == "OPEN", Self.isDeadline(summary) else { return nil }
            return summary
        default: return nil
        }
    }

    private static func singleLine(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        let clean = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !clean.isEmpty, clean.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return clean
    }

    private static func isDeadline(_ value: String) -> Bool {
        let fields = value.split(separator: " ")
        guard fields.count == 3, fields[2] == "截止", fields[0].last == "日" else { return false }
        let date = fields[0].dropLast().split(separator: "月", omittingEmptySubsequences: false)
        let time = fields[1].split(separator: ":", omittingEmptySubsequences: false)
        guard date.count == 2, time.count == 2, let month = Int(date[0]), let day = Int(date[1]),
              let hour = Int(time[0]), let minute = Int(time[1]),
              (1...12).contains(month), (1...31).contains(day), (0...23).contains(hour), (0...59).contains(minute),
              StudyClock.date(String(format: "2000-%02d-%02d", month, day)) != nil else { return false }
        return value == String(format: "%d月%d日 %02d:%02d 截止", month, day, hour, minute)
    }

    /// A feed image remains owned by the post. Never supply or infer an image
    /// from a linked item, invitation, private file or unavailable reference.
    public func sharesCampusPhoto(_ images: [String]) -> Bool {
        guard images.count == 1, images.first == coverUrl, MediaURL.localID(coverUrl) != nil,
              ["DISH","CAT","PLACE"].contains(kind), state != "UNAVAILABLE",
              case .entry? = target else { return false }
        return true
    }
    public var label: String {
        switch kind {
        case "MARKET": return "跳蚤市场"
        case "POLL": return "校园投票"
        case "CAT": return "校园猫"
        case "DISH": return "食堂指南"
        case "PLACE": return "校园地图"
        case "FILE": return "共享文件"
        case "TOPIC": return "圈内话题"
        case "CIRCLE": return "兴趣圈"
        case "POST": return detail ?? "原 PO"
        case "PRACTICE": return "成长练习"
        case "GUIDE": return "成长指南"
        default: return "校园分享"
        }
    }
    public var action: String? {
        if kind == "MARKET", state == "RESERVED" { return "暂不在售" }
        if kind == "MARKET" || kind == "DISH", let priceCents {
            return priceCents == 0 ? "免费送" : Self.price(priceCents)
        }
        if kind == "POLL" { return state == "CLOSED" ? "看结果" : "去看看" }
        if kind == "CIRCLE" { return state == "JOIN" ? "去加入" : "进圈" }
        if kind == "FILE" { return "打开" }
        if kind == "PRACTICE" { return "去练习" }
        return nil
    }
    public static func price(_ cents: Int) -> String {
        let rest = cents % 100
        return "¥\(cents / 100)" + (rest == 0 ? "" : String(format: ".%02d", rest))
    }
}

public extension APIClient {
    func attachment(url: String) async throws -> CampusAttachment {
        try await request(path: "posts/card", query: [URLQueryItem(name: "url", value: url)])
    }

    func channelFile(circle: Int64, file: Int64) async throws -> ChannelFile {
        try await request(path: "circles/\(circle)/resources/\(file)")
    }
}
