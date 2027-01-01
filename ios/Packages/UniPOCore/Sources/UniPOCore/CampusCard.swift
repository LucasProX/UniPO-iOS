import Foundation

public extension CampusLink {
    var shareKind: String? {
        switch self {
        case .post: return "校园 PO"
        case .market: return "跳蚤市场"
        case .channel: return "兴趣圈"
        case .group: return "校园群"
        case .discussion: return "圈内话题"
        case .guide: return "成长指南"
        case .practice: return "成长练习"
        case .activity: return "校园活动"
        case .entry: return "校园共建"
        case .bulletin: return "校内通知"
        case .meetings, .tool, .reviewReceipt, .reportCase, .resource: return nil
        }
    }
    var sharePath: String? {
        switch self {
        case .post(let id): return "post/\(id)"
        case .market(let id): return "market/\(id)"
        case .channel(let id): return "circle/\(id)"
        case .group(let id): return "group/\(id)"
        case .discussion(let group, let id): return "circle/\(group)/topic/\(id)"
        case .guide(let slug): return "guide/\(slug)"
        case .practice(let key): return "practice/\(key)"
        case .activity(let id): return "activity/\(id)"
        case .entry(let id): return "entry/\(id)"
        case .bulletin(let key): return "bulletin/\(key)"
        case .meetings, .tool, .reviewReceipt, .reportCase, .resource: return nil
        }
    }
}

/// Service identifiers prevent accidental routing between installations.
/// The receiving API must still check membership and the item's current visibility.
public struct CampusCard: Hashable, Identifiable {
    public let target: CampusLink
    public let title: String
    public let detail: String
    public let rawURL: String
    public let label: String
    public var id: String { rawURL }
    public var message: String { "【\(label)】\(title)\n\(rawURL)" }

    public static func origin(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(),
              ["http", "https"].contains(scheme), !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        let suffix = url.port.flatMap { $0 == (scheme == "http" ? 80 : 443) ? nil : ":\($0)" } ?? ""
        return scheme + "://" + host + suffix
    }

    public static func resolve(_ payload: String, space: String) -> CampusLink? {
        let prefix = "unipo://card/" + space + "/"
        guard space.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil,
              space.utf8.count == 16, payload.utf8.count <= 256, payload.hasPrefix(prefix) else { return nil }
        let suffix = String(payload.dropFirst(prefix.count))
        guard let url = URL(string: "unipo://" + suffix), let result = CampusLink(url: url),
              result.shareKind != nil, result.sharePath == suffix else { return nil }
        return result
    }

    public static func line(_ text: String, limit: Int) -> String {
        let raw = text.replacingOccurrences(of: #"[\x00-\x1f\x7f\x{202a}-\x{202e}\x{2066}-\x{2069}\s]+"#,
                                             with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var line = ""
        for char in raw {
            guard line.utf16.count + String(char).utf16.count <= limit else { break }
            line.append(char)
        }
        return line.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init?(target: CampusLink, title: String, detail: String = "", space: String) {
        guard let path = target.sharePath, let kind = target.shareKind else { return nil }
        let raw = "unipo://card/" + space + "/" + path
        guard Self.resolve(raw, space: space) == target else { return nil }
        self.rawURL = raw
        self.label = kind
        self.target = target
        let compact = Self.line(title, limit: 120)
        self.title = compact.isEmpty ? "分享一条" + kind : compact
        self.detail = Self.line(detail, limit: 200)
    }

    public init?(message: String, space: String) {
        guard message.first == "【", message.utf16.count <= 440 else { return nil }
        let lines = message.components(separatedBy: "\n")
        guard lines.count == 2, let route = Self.resolve(lines[1], space: space),
              let label = route.shareKind else { return nil }
        let prefix = "【\(label)】"
        guard lines[0].hasPrefix(prefix) else { return nil }
        self.init(target: route, title: String(lines[0].dropFirst(prefix.count)), space: space)
        guard self.message == message else { return nil }
    }
}
