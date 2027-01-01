import Foundation

/// Only read routes are externally addressable. Opening a URL cannot send
/// messages, sign up, import files, switch accounts or accept an offer.
public enum CampusLink: Hashable {
    case post(Int64)
    case market(Int64)
    case reviewReceipt(Int64)
    case reportCase(Int64)
    case meetings(Int64)
    case channel(Int64)
    case group(Int64)
    case discussion(Int64, Int64)
    case resource(Int64, Int64)
    case guide(String)
    case practice(String)
    case activity(Int64)
    case entry(Int64)
    case bulletin(String)
    case tool(String)

    public init?(url: URL) {
        guard url.scheme?.lowercased() == "unipo", let key = url.host,
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, !url.absoluteString.contains("%"),
              !url.absoluteString.hasSuffix("/"), !url.path.contains("//"), url.absoluteString.utf8.count <= 256 else { return nil }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        func numeric(_ value: String) -> Int64? {
            guard let id = Int64(value), id > 0, String(id) == value else { return nil }
            return id
        }
        if parts.count == 2, key == "market", parts[1] == "meetings", let id = numeric(parts[0]) {
            self = .meetings(id)
            return
        }
        if parts.count == 3, key == "circle", ["topic", "file"].contains(parts[1]),
           let group = numeric(parts[0]), let discussion = numeric(parts[2]) {
            self = parts[1] == "topic" ? .discussion(group, discussion) : .resource(group, discussion)
            return
        }
        guard parts.count == 1, let value = parts.first else { return nil }
        switch key {
        case "practice":
            guard value.range(of: #"^[a-z]{1,36}-[1-8]$"#, options: .regularExpression) != nil else { return nil }
            self = .practice(value)
        case "guide", "tools":
            guard (1...72).contains(value.utf8.count),
                  value.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
            self = key == "guide" ? .guide(value) : .tool(value)
        case "bulletin":
            guard let uuid = UUID(uuidString: value) else { return nil }
            self = .bulletin(uuid.uuidString.lowercased())
        default:
            guard let id = numeric(value) else { return nil }
            switch key {
            case "post": self = .post(id)
            case "review": self = .reviewReceipt(id)
            case "report-case": self = .reportCase(id)
            case "market": self = .market(id)
            case "circle": self = .channel(id)
            case "group": self = .group(id)
            case "activity": self = .activity(id)
            case "entry": self = .entry(id)
            default: return nil
            }
        }
    }
}
