import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// System lanes have separate identities from an author's optional labels.
public enum CampusLane: String, CaseIterable, Identifiable, Sendable {
    case all = "ALL", daily = "DAILY", fun = "FUN", question = "QUESTION", item = "ITEM"
    case buddy = "BUDDY", club = "CLUB", other = "OTHER", letter = "LETTER"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "全部"
        case .daily: return "日常"
        case .fun: return "校园趣事"
        case .question: return "求助"
        case .item: return "失物招领"
        case .buddy: return "找搭子"
        case .club: return "社团"
        case .other: return "其他"
        case .letter: return LetterStamp.topic
        }
    }
    public static let wall = allCases.filter { $0 != .letter }
    public static let choices = wall.filter { $0 != .all }
    public static func legacy(_ value: String?) -> Self? {
        switch value {
        case "社团招新", "招新": return .club
        case "寻物", "招领": return .item
        case "趣事": return .fun
        default: return allCases.first { $0.title == value && $0 != .all }
        }
    }
}

/// The inner pager consumes every swipe except a deliberate move out of the
/// first or last lane. Leave the system back edge and vertical reading alone.
public enum CampusPaging {
    public static func step(startX: CGFloat, dx: CGFloat, dy: CGFloat, projectedX: CGFloat,
                            wall: CampusLane? = nil) -> Int? {
        guard startX >= 22, abs(dx) >= 32, abs(dx) >= abs(dy) * 1.8,
              abs(dx) >= 68 || (projectedX * dx > 0 && abs(projectedX) >= 138) else { return nil }
        let step = dx < 0 ? 1 : -1
        if let wall, (step > 0 ? wall != CampusLane.wall.last : wall != CampusLane.wall.first) { return nil }
        return step
    }
}

public enum CampusLabels {
    public static func split(_ input: String) -> [String] {
        var unique = Set<String>()
        return input.split { $0.isWhitespace || "#＃,，".contains($0) }.map(String.init)
            .filter { unique.insert($0).inserted }
    }

    public static func issue(_ labels: [String]) -> String? {
        if labels.joined(separator: ",").unicodeScalars.count > 240 { return "标签合计最多 240 个字" }
        if labels.contains(where: { $0.unicodeScalars.count > 40 || $0.rangeOfCharacter(from: .controlCharacters) != nil }) {
            return "单个标签最多 40 个字"
        }
        return nil
    }
}

/// List previews may spend a line on a paragraph break, never a blank
/// paragraph. Preserve the source (including indentation) for details and sharing.
public enum CampusPreview {
    public static func body(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .filter { !$0.allSatisfy(\.isWhitespace) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public extension PostView {
    var campusLane: CampusLane {
        if let lane, let value = CampusLane(rawValue: lane), value != .all { return value }
        if isLetter { return .letter }
        switch wall?.kind {
        case "QUESTION": return .question
        case "BUDDY": return .buddy
        case "LOST", "FOUND": return .item
        default: return CampusLane.legacy(tagList.first) ?? .daily
        }
    }
    var authorLabels: [String] {
        if let labels { return labels }
        return tagList.dropFirst(isLetter ? 2 : 0).filter { CampusLane.legacy($0) == nil }
    }

    // Only pathway_stories populates guide. Its questions always have a
    // QUESTION wall. Neither author labels nor a GUIDE attachment qualifies.
    var isPathwayExperience: Bool {
        lane == CampusLane.daily.rawValue && wall == nil && guideID != nil
    }
    var streamSourceTitle: String {
        if isLetter { return stamp.rawValue }
        return isPathwayExperience ? "专业经验" : campusLane.title
    }
    private var guideID: String? {
        guard let id = guide?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return id
    }
    var activeGuide: String? { expired == true ? nil : guideID }
    var visibleAttachment: CampusAttachment? { expired == true ? nil : attachment }
    var hasVisibleLink: Bool { expired != true && (activity != nil || task != nil) }
}

public enum CircleOrder: String, CaseIterable, Identifiable, Sendable {
    case standard = "default", members, newest
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .standard: return "默认"
        case .members: return "人数最多"
        case .newest: return "最新创建"
        }
    }
}

/// A discussion and a PO may have the same numeric id. Reject mixed or mismatched response bodies.
public enum CampusStreamItem: Identifiable, Decodable, Hashable {
    case post(PostView)
    case discussion(ChannelTopic, circleName: String)

    public var id: String {
        switch self {
        case .post(let row): return "P:\(row.id)"
        case .discussion(let row, _): return "T:\(row.id)"
        }
    }
    public var post: PostView? {
        if case .post(let row) = self { return row }
        return nil
    }
    public var authorUID: String {
        switch self {
        case .post(let row): return row.author.uid
        case .discussion(let row, _): return row.author.uid
        }
    }

    private enum CodingKeys: CodingKey { case id, post, topic, circleName }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let key = try values.decode(String.self, forKey: .id)
        let po = try values.decodeIfPresent(PostView.self, forKey: .post)
        let topic = try values.decodeIfPresent(ChannelTopic.self, forKey: .topic)
        if let po, po.id > 0, topic == nil, key == "P:\(po.id)" {
            self = .post(po)
        } else if let topic, topic.id > 0, topic.circleId > 0, topic.parentId == nil,
                  po == nil, key == "T:\(topic.id)" {
            self = .discussion(topic, circleName: try values.decode(String.self, forKey: .circleName))
        } else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: values, debugDescription: "Invalid campus feed entry")
        }
    }
}

public typealias CampusStreamPage = CommunityPage<CampusStreamItem>

extension CommunityPage where Entry == CampusStreamItem {
    init(_ plain: PostPage) {
        self.init(items: plain.items.map(CampusStreamItem.post), nextCursor: plain.nextCursor,
                  hasMore: plain.hasMore, limit: plain.limit)
    }
}
extension APIClient {
    public func campusStream(board: String, cursor: String? = nil, limit: Int = 20) async throws -> CampusStreamPage {
        if board == "recommend" {
            return try await request(path: "posts/stream", query: parameters(["limit": String(limit)], cursor: cursor))
        }
        let channel = board == "school" ? "ALL" : board.uppercased()
        let page: PostPage = try await request(path: "posts/site",
            query: parameters(["channel": channel, "limit": String(limit)], cursor: cursor))
        return CampusStreamPage(page)
    }
}
