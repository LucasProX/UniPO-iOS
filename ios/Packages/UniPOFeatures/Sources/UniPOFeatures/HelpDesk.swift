import SwiftUI
import UniPOCore
import UniPOUI

extension AuthStore {
    var postListScope: String {
        "\(circleAccessScope):\(profile?.collegeId ?? 0):\(profile?.majorId ?? 0)"
    }
}

/// Lists outside the ranked feed use the same visibility rules for quoted posts,
/// circle files and topics. Keep the public PO in place while checking its card.
@MainActor @Observable
final class PostPreviewList {
    let page = CommunityList<PostView>()
    private(set) var scope = ""
    private(set) var generation = 0
    private var pending = true

    func bind(_ key: String) {
        guard key != scope else { return }
        scope = key
        page.clear()
        pending = true
    }

    func load(_ key: String, automatic: Bool = false, more: Bool = false,
              fetch: (String?) async throws -> CommunityPage<PostView>) async {
        guard !Task.isCancelled, scope == key else { return }
        if automatic {
            guard pending else { return }
        } else if page.loading || pending { return }
        let ticket = generation
        await page.reload(more: more, preservingWindow: automatic, loader: fetch)
        guard !Task.isCancelled, scope == key, generation == ticket else { return }
        pending = false
    }

    /// A late detail notification may update text and counts, but cannot
    /// restore a withheld preview. Only a fresh page can grant that access.
    func update(_ value: PostView) {
        guard let old = page.rows.first(where: { $0.id == value.id }) else { return }
        var entry = value
        if let card = entry.attachment, card.requiresPreviewRefresh,
           pending || old.attachment?.target != card.target {
            entry.attachment = nil
        }
        page.update(entry)
    }

    func returned() {
        // A leave or deletion notification may already have started this check.
        guard !pending else { return }
        invalidate { $0.requiresPreviewRefresh || $0.kind == "CIRCLE" }
    }

    func channelChanged(_ note: Notification) {
        if let id = note.object as? Int64 {
            invalidate { card in
                switch card.target {
                case .resource(let circle, _), .discussion(let circle, _), .channel(let circle): return circle == id
                default: return false
                }
            }
        } else if let change = note.object as? ChannelStreamChange {
            switch change {
            case .joined(let id): invalidate { $0.target == .channel(id) }
            case .deleted(let topic), .updated(let topic):
                guard topic.parentId == nil else { return }
                invalidate { $0.target == .discussion(topic.circleId, topic.id) }
            default: break
            }
        } else if note.object == nil {
            invalidate { $0.privateCircle || $0.kind == "CIRCLE" }
        }
    }

    func invalidate(force: Bool = false, matching: (CampusAttachment) -> Bool) {
        let affected = page.rows.filter { $0.attachment.map(matching) == true }
        guard force || page.loading || !affected.isEmpty else { return }
        if page.loading {
            // Revoke CommunityList's operation token, including in-flight pagination.
            page.clear(preservingWindow: true)
        } else {
            for var post in affected {
                post.attachment = nil
                page.update(post)
            }
        }
        pending = true
        generation &+= 1
    }
}

struct PostPreviewMonitor: ViewModifier {
    let list: PostPreviewList
    let scope: String
    let reload: () async -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let visible = list.scope == scope && !auth.resolvingCircleAccess && phase == .active
        return content
            .opacity(visible ? 1 : 0).allowsHitTesting(visible).accessibilityHidden(!visible)
            .task(id: "\(scope)|\(list.generation)|\(phase == .active)") {
                guard !Task.isCancelled else { return }
                list.bind(scope)
                guard phase == .active, !auth.resolvingCircleAccess else { return }
                await reload()
            }
            .onChange(of: phase) { _, next in
                if next == .background { list.invalidate { $0.requiresPreviewRefresh || $0.kind == "MARKET" } }
            }
            .onCampusBlock(auth) { change in
                if change.blocked {
                    for row in list.page.rows where row.author.uid == change.uid { list.page.remove(row.id) }
                }
                list.invalidate(force: true) { !["GUIDE", "PRACTICE"].contains($0.kind) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { note in
                list.channelChanged(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { note in
                let id = note.object as? Int64
                list.invalidate { card in
                    guard case .market(let item)? = card.target else { return false }
                    return id == nil || id == item
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoPostDeleted)) { note in
                guard let id = note.object as? Int64 else { return }
                list.page.remove(id)
                list.invalidate { $0.target == .post(id) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoPostPublished)) { _ in
                list.invalidate(force: true) { $0.requiresPreviewRefresh }
            }
    }
}

private enum HelpKind: String, CaseIterable, Identifiable {
    case all = "", buddy = "BUDDY", question = "QUESTION", lost = "LOST", found = "FOUND"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .buddy: return "找搭子"
        case .question: return "求助"
        case .lost: return "寻物"
        case .found: return "招领"
        }
    }
    var tag: String { isItem ? "失物招领" : title }
    var isItem: Bool { self == .lost || self == .found }
    var filters: [String] { isItem ? WallInput.items : self == .buddy ? WallInput.meetups : [] }
    init(tag: String) {
        switch tag {
        case "求助": self = .question
        case "失物招领": self = .lost
        case "找搭子": self = .buddy
        default: self = .all
        }
    }
}

struct HelpDesk: View {
    @Environment(AuthStore.self) private var auth
    @State private var list = PostPreviewList()
    private var page: CommunityList<PostView> { list.page }
    @State private var selected: HelpKind
    @State private var filter: String
    @State private var mode: String
    @State private var opened: PostView?
    @State private var write: HelpKind?
    @State private var choosing = false
    private var scope: String { "\(auth.postListScope):\(selected.rawValue):\(mode):\(filter)" }

    private let modes = [("open","进行中"), ("recent","最近"), ("joined","我加入的"), ("mine","我发起的")]
    private var visibleModes: [(String, String)] {
        modes.filter { $0.0 != "joined" || selected == .all || selected == .buddy }
    }
    init(kind: String = "", category: String = "", mode: String = "open") {
        _selected = State(initialValue: HelpKind(rawValue: kind) ?? .all)
        _filter = State(initialValue: category)
        _mode = State(initialValue: mode)
    }

    var body: some View {
        VStack(spacing: 0) {
            UniChoiceBar("互助类型", selection: $selected, values: HelpKind.allCases) { $0.title }.padding(.horizontal, 16).padding(.top, 6)
            filters
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(page.rows) { post in
                        PostCardView(post: post, onOpen: { opened = $0 }, onCircleReturn: list.returned)
                    }
                    CommunityFooter(page: page, empty: "暂无匹配的互助", icon: "person.2") { await load(more: $0) }
                    if page.fetched && page.rows.isEmpty && page.error == nil {
                        if filter.isEmpty { Button("发起互助") { compose() } }
                        else { Button("清除分类") { filter = "" } }
                    }
                }
            }.background(UniColor.paper)
                .studentPlates(page.rows.map(\.author.uid))
                .refreshable { await load() }
        }
        .navigationTitle("校园互助").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement: .topBarTrailing) {
                Button { compose() } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("发起互助")
            }
        }
        .uniConfirmationDialog("今天需要什么？", isPresented: $choosing, titleVisibility: .visible) {
            ForEach(HelpKind.allCases.filter { $0 != .all }) { choice in
                Button(choice.title) { write = choice }
            }
        }
        .onChange(of: selected) { prev, next in
            if !prev.isItem || !next.isItem { filter = "" }
            if mode == "joined" && next != .all && next != .buddy { mode = "open" }
        }
        .modifier(PostPreviewMonitor(list: list, scope: scope) { await load(automatic: true) })
        .onChange(of: auth.postListScope) { _, _ in opened = nil; write = nil }
        .postPage($opened, onReturn: list.returned)
        .fullScreenCover(item: $write) { type in
            ComposeSheet(initialTags: [type.tag], initialWallType: type.rawValue).environment(auth)
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoMeetupChanged)) { _ in
            list.invalidate(force: true) { $0.requiresPreviewRefresh }
        }
        .applyingPostMetrics(auth) { change in
            if let existing = page.rows.first(where:{ $0.id == change.post }) { page.update(change.apply(existing)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostUpdated)) { note in
            guard let post = note.object as? PostView else { return }
            if mode == "open" && post.wall?.active != true { page.remove(post.id) } else { list.update(post) }
        }
    }
    private var filters: some View {
        HStack(spacing: 4) {
            StripPicker(labels: visibleModes.map { $0.1 }, selected: modes.first { $0.0 == mode }?.1 ?? "",
                        tint: ExchangeColor.green) { next in
                mode = modes.first { $0.1 == next }?.0 ?? "open"
            }
            if !selected.filters.isEmpty {
                UniMenu {
                    UniMenuOption("全部分类") { filter = "" }
                    ForEach(selected.filters, id: \.self) { item in
                        UniMenuOption(item) { filter = item }
                    }
                } label: {
                    HStack(spacing: 3) {
                        if !filter.isEmpty { Text(filter).font(.footnote) }
                        Image(systemName: filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }.padding(.trailing, 16).frame(minHeight: 44)
                }.accessibilityLabel("筛选分类").tint(ExchangeColor.green)
            }
        }.padding(.vertical, 3)
    }

    private func compose() {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        if selected == .all { choosing = true } else { write = selected }
    }
    private func load(automatic: Bool = false, more: Bool = false) async {
        let kind = selected.rawValue, category = filter, query = mode
        await list.load(scope, automatic: automatic, more: more) { cursor in
            try await APIClient.shared.wallPosts(mode: query, kind: kind, category: category, cursor: cursor)
        }
    }
}

struct TopicHelpDoor: View {
    let tag: String
    var body: some View {
        let kind = HelpKind(tag: tag)
        if kind != .all {
            UniNavigationLink { CampusGate { HelpDesk(kind: kind.rawValue) } } label: {
                HStack {
                    Label(tag == "失物招领" ? "对照寻物和招领" : "查看进行中的" + tag, systemImage: "person.2")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.font(.subheadline.weight(.medium)).foregroundStyle(ExchangeColor.green)
                    .padding(14).background(ExchangeColor.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain)
        }
    }
}
