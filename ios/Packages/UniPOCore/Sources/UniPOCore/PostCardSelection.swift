import Foundation

public enum CardSection: String, CaseIterable, Identifiable, Sendable {
    case market = "闲置", poll = "投票", circle = "兴趣圈", file = "共享文件", discussion = "圈内话题"
    case guide = "成长指南", practice = "练习", post = "校园 PO", cat = "校园猫", dish = "食堂", place = "地图"
    public var id: Self { self }
    public var needsCircle: Bool { self == .file || self == .discussion }
    public var filters: [String] {
        switch self {
        case .market: return ["我发布的", "我收藏的", "全部在售"]
        case .circle: return ["已加入", "本校全部"]
        default: return []
        }
    }
}

/// The menu and the quick strip are two presentations of one set of choices.
/// Activities and tasks have their own request fields and are unavailable on the wall.
public enum PostCardTarget: Hashable, Identifiable, Sendable {
    case site(CardSection), activity, task
    public var id: Self { self }
    public var title: String {
        switch self {
        case .site(let section): return section.rawValue
        case .activity: return "校园活动"
        case .task: return "主线任务"
        }
    }
    public enum Group: String, CaseIterable, Identifiable, Sendable {
        case campus = "校园生活", circles = "兴趣圈", study = "学习与成长"
        public var id: Self { self }
        public func choices(includeTasks: Bool) -> [PostCardTarget] {
            let items: [PostCardTarget]
            switch self {
            case .campus:
                items = [.site(.market), .site(.poll), .activity, .site(.post), .site(.cat), .site(.dish), .site(.place)]
            case .circles: items = [.site(.circle), .site(.discussion), .site(.file)]
            case .study: items = [.site(.guide), .site(.practice), .task]
            }
            return items.filter {
                if case .site = $0 { return true }
                return includeTasks
            }
        }
    }

    public static func choices(includeTasks: Bool) -> [Self] {
        Group.allCases.flatMap { $0.choices(includeTasks: includeTasks) }
    }
}

public struct AttachmentChoice: Identifiable, Hashable {
    public let link: CampusLink
    public let title: String
    public let line: String
    public var image: String? = nil
    public var id: CampusLink { link }
}

public struct AttachmentChoices {
    public let items: [AttachmentChoice]
    public let cursor: String?
    public let hasMore: Bool

    init(items: [AttachmentChoice], cursor: String?, hasMore: Bool = false) {
        self.items = items
        self.hasMore = hasMore
        self.cursor = hasMore ? cursor : nil
    }
}

/// Each section, search phrase and circle has a fresh pager. An empty page can
/// be followed by a match, e.g. when the server returned only the current PO.
public struct PostCardPager {
    public private(set) var items: [AttachmentChoice] = []
    public private(set) var cursor: String?
    public private(set) var needsRefresh = false
    private var seen = Set<CampusLink>()
    private var cursors = Set<String>()
    public init() {}

    public mutating func apply(_ page: AttachmentChoices, after requested: String?) throws {
        guard requested == nil || (requested == cursor && !needsRefresh) else {
            throw ToolIssue("列表已变化，请重新选择。")
        }
        if page.hasMore {
            guard let next = page.cursor, !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  requested == nil || !cursors.contains(next) else {
                needsRefresh = true
                cursor = nil
                throw ToolIssue("下一页已失效，请从头刷新。")
            }
        }
        // Commit only a complete page. A failed refresh keeps the visible rows.
        if requested == nil { self = Self() }
        for item in page.items where seen.insert(item.id).inserted { items.append(item) }
        if let next = page.cursor { cursors.insert(next) }
        cursor = page.cursor
    }
}

public extension APIClient {
    func choices(_ section: CardSection, excluding: Int64?, filter: Int = 0,
                 text: String = "", group: Int64? = nil, cursor: String? = nil) async throws -> AttachmentChoices {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func search(_ items: [AttachmentChoice]) -> [AttachmentChoice] {
            if phrase.isEmpty { return items }
            return items.filter { ($0.title + $0.line).localizedCaseInsensitiveContains(phrase) }
        }
        if section == .circle || (section.needsCircle && group == nil) {
            let mode = section == .circle && filter == 1 ? "all" : "joined"
            let page = try await campusCircles(mode, text: phrase, cursor: cursor)
            return AttachmentChoices(items: page.items.map {
                AttachmentChoice(link: .channel($0.id), title: $0.name, line: "\($0.memberCount) 位成员 · \($0.category)")
            }, cursor: page.nextCursor, hasMore: page.hasMore)
        }
        switch section {
        case .market:
            let mode = filter == 1 ? "favorites" : (filter == 2 ? "all" : "mine")
            let page = try await marketItems(mode: mode, text: phrase, cursor: cursor)
            return AttachmentChoices(items: page.items.filter(\.active).map {
                let cost = $0.priceCents == 0 ? "免费送" : CampusAttachment.price($0.priceCents)
                return AttachmentChoice(link: .market($0.id), title: $0.title,
                                        line: cost + " · " + $0.condition, image: $0.photos.first?.url)
            }, cursor: page.nextCursor, hasMore: page.hasMore)
        case .file:
            guard let group else { break }
            let page = try await channelResources(group, search: phrase, cursor: cursor)
            return AttachmentChoices(items: page.items.map {
                AttachmentChoice(link: .resource(group, $0.id), title: $0.title, line: $0.fileName)
            }, cursor: page.nextCursor, hasMore: page.hasMore)
        case .discussion:
            guard let group else { break }
            let page = try await channelTopics(group, search: phrase, cursor: cursor)
            return AttachmentChoices(items: page.items.map {
                AttachmentChoice(link: .discussion(group, $0.id), title: $0.title, line: $0.author.nickname)
            }, cursor: page.nextCursor, hasMore: page.hasMore)
        case .guide:
            let map = try await pathways()
            let items = map.topics.map { AttachmentChoice(link: .guide($0.id), title: $0.title, line: $0.groupName) }
            return AttachmentChoices(items: search(items), cursor: nil)
        case .practice:
            let tracks = try await studyCatalog()
            let items = tracks.tracks.flatMap(\.steps).map {
                AttachmentChoice(link: .practice($0.id), title: $0.title, line: "第 \($0.term) 学期 · \($0.minutes) 分钟")
            }
            return AttachmentChoices(items: search(items), cursor: nil)
        case .post:
            let page: PostPage
            if phrase.isEmpty { page = try await feed(cursor: cursor) }
            else { page = try await searchPosts(query: phrase, cursor: cursor) }
            let posts = page.items.filter { $0.id != excluding && $0.status != "pending" && $0.expired != true }
            return AttachmentChoices(items: posts.map {
                AttachmentChoice(link: .post($0.id), title: $0.title, line: $0.author.nickname, image: $0.images?.first)
            }, cursor: page.nextCursor, hasMore: page.hasMore)
        case .poll, .cat, .dish, .place:
            let kind: CampusKind = section == .poll ? .poll : (section == .cat ? .cat : (section == .dish ? .dish : .place))
            let page = try await campusPage(kind: kind, cursor: cursor, q: phrase)
            let items = page.items.filter { $0.live && $0.id > 0 && $0.kind == kind && $0.parentId == nil }.map {
                AttachmentChoice(link: .entry($0.id), title: $0.title, line: $0.category, image: $0.imageUrl)
            }
            return AttachmentChoices(items: items, cursor: page.nextCursor, hasMore: page.hasMore)
        case .circle: break
        }
        return AttachmentChoices(items: [], cursor: nil)
    }
}
