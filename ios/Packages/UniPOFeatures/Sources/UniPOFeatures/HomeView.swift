import SwiftUI
import UniPOCore
import UniPOUI

// Use the same invalidation path for the recommendation window and every wall lane.
// Work in the currently displayed window only. A stale in-flight page must not restore
// a removed row, or a title quoted by another post.
@MainActor extension FeedStore {
    func withdrawStreamEntry(_ target: CampusLink) {
        let quoted = posts.filter { $0.attachment?.target == target }
        let key: String
        switch target {
        case .post(let id): key = "P:\(id)"
        case .discussion(_, let id): key = "T:\(id)"
        default: return
        }
        guard isLoading || isLoadingMore || !quoted.isEmpty || items.contains(where: { $0.id == key }) else { return }
        invalidateWindow()
        switch target {
        case .post(let id): remove(postID: id)
        case .discussion(_, let id): remove(discussionID: id)
        default: return
        }
        for var post in quoted {
            post.attachment = nil
            replace(post)
        }
    }

    func filterStreamAuthor(_ uid: String) {
        remove(blockedUID: uid)
        // A regular PO can quote someone else's listing, post or campus entry.
        // The preview does not identify its author. Resolve it again on the server.
        for var post in posts {
            guard let card = post.attachment, !["PRACTICE", "GUIDE"].contains(card.kind) else { continue }
            post.attachment = nil
            replace(post)
        }
    }

    func recheckCircleCards(_ id: Int64, joined: Bool) {
        if joined {
            // JOIN covers the real target. The next authoritative page reveals the file or topic.
            if isLoading || isLoadingMore || posts.contains(where: { $0.attachment?.target == .channel(id) }) {
                invalidateWindow()
            }
        } else {
            invalidateWindow()
            remove(circleID: id)
        }
    }

    func refreshMarketReference(_ id: Int64) {
        if isLoading || isLoadingMore || posts.contains(where: { $0.attachment?.target == .market(id) }) {
            invalidateWindow()
        }
    }
}

struct HomeView: View {
    var systemUnread = 0
    @Environment(AuthStore.self) private var auth

    @State private var recommendations = FeedStore()
    @State private var following = FeedStore()
    @State private var college = FeedStore()
    @State private var major = FeedStore()
    @State private var anchors: [String: String] = [:]
    @State private var boundScope: String?
    private var scope: String {
        "\(auth.authenticationRevision):\(auth.isRestoring):\(auth.isSessionRecoveryPending):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(auth.profile?.collegeId ?? 0):\(auth.profile?.majorId ?? 0)"
    }
    private var feeds: [FeedStore] { [recommendations, following, college, major] }
    private var feed: FeedStore {
        switch board {
        case FeedStore.followingBoard: return following
        case "college": return college
        case "major": return major
        default: return recommendations
        }
    }
    private var anchor: Binding<String?> {
        let selected = board
        return Binding(get: { anchors[selected] }, set: { value in
            if let value, selected == board, !feed.isLoading { anchors[selected] = value }
        })
    }
    @Namespace private var postZoom
    @State private var selectedPost: PostView?
    @State private var discussFirst = false
    @State private var previousViewerID: Int64?
    @State private var searching = false
    @State private var lookingForStudent = false
    @State private var firstPost = false
    @State private var choosingBoard = false
    @State private var pendingBoard: String?
    @State private var schoolPanel = false
    @State private var detailReturn: UInt64 = 0

    @State private var board = "recommend"
    @State private var wallLane = CampusLane.all
    @State private var reselect: UInt64 = 0
    @State private var atTop = true
    @State private var movingForward = true
    private var posts: [PostView] { feed.posts }
    private var errorMessage: String? { feed.errorMessage }

    // Navigation retains only the identifiers needed to recheck membership and blocks.
    private struct ChannelPage: Hashable {
        let circle: Int64
        let discussion: Int64?
        let author: String
    }
    @State private var channelPage: ChannelPage?
    @Environment(\.scenePhase) private var scene
    @Environment(\.campusFeedVisible) private var feedVisible
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var boards: [(String,String)] { HomeBoardPicker.options }

    private var campusRoot: some View {
        VStack(spacing: 0) {
            SchoolHome(panelPresented: $schoolPanel) { searching = true }
            HomeBoardPicker(board: board, choose: choose)
            if board == "school" {
                WallTopics(detailReturn:detailReturn,onReturn:returnedFromDetail,selection:$wallLane,
                           reselect:reselect,leave:step)
                    .transition(boardMotion)
            } else {
                reading.id(board).transition(boardMotion)
            }
        }
        .background(UniColor.surface)
        .studentPlates(board == "school" || boundScope != scope ? [] : feed.items.map(\.authorUID))
        .uniNavigationDestination(item: $channelPage) { target in
            Group {
                if let id = target.discussion {
                    ChannelThread(group: target.circle, id: id)
                } else {
                    ChannelSpace(id: target.circle)
                }
            }
            .environment(auth)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        }
        .onChange(of: channelPage) { before, after in
            if before != nil && after == nil { returnedFromDetail() }
        }
    }

    var body: some View {
        campusRoot
        .task(id: scope) {
            if boundScope != scope {
                if let userID = auth.profile?.id {
                    if let previousViewerID, previousViewerID != userID { selectedPost = nil }
                    previousViewerID = userID
                }
                channelPage = nil
                boundScope = scope
                wallLane = .all
                anchors.removeAll()
                feeds.forEach { $0.clear(revision: auth.authenticationRevision) }
            }
            guard !auth.isRestoring, !auth.isSessionRecoveryPending else { return }
            if needsIdentity(board) && !auth.isAuthenticated { board = "recommend" }
            await restoreIfNeeded()
        }
        .onChange(of: auth.loginRequested) { _, requested in
            guard let destination = pendingBoard, !requested else { return }
            pendingBoard = nil
            if auth.isAuthenticated { choose(destination) }
        }
        .onChange(of: auth.profile?.schoolId) { old, new in
            if old != nil, old != new { selectedPost = nil; searching = false }
        }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-post-detail"), selectedPost == nil {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                selectedPost = posts.first
            }
            #endif
        }
        .onChange(of: scene) { _, phase in
            if phase == .background, auth.isAuthenticated {
                feeds.forEach { $0.remove(circleID: nil) }
            } else if phase == .active { Task { await restoreIfNeeded() } }
        }
        .onChange(of: feed.isLoading) { _, loading in
            if !loading && feed.errorMessage == nil && feed.requiresRefresh {
                Task { await restoreIfNeeded() }
            }
        }
        .onChange(of: feedVisible) { _, visible in
            if visible { Task { await restoreIfNeeded() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { handleChannelChange($0) }
        .onReceive(NotificationCenter.default.publisher(for: .unipoRelationshipsChanged)) { event in
            if let change = event.object as? CampusBlockChange {
                guard change.revision == auth.authenticationRevision else { return }
                if change.blocked {
                    feeds.forEach { $0.filterStreamAuthor(change.uid) }
                    if selectedPost?.author.uid == change.uid { selectedPost = nil }
                    if channelPage?.author == change.uid { channelPage = nil }
                } else { feeds.forEach { $0.invalidateWindow(restartRanking: true) } }
            } else { following.invalidateWindow() }
            Task { await restoreIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostPublished)) { _ in
            feeds.forEach { $0.invalidateWindow(restartRanking: true) }
            Task { await restoreIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostDeleted)) { note in
            guard let id = note.object as? Int64 else { return }
            feeds.forEach { $0.withdrawStreamEntry(.post(id)) }
            if selectedPost?.id == id { selectedPost = nil }
            Task { await restoreIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { note in
            guard let id = note.object as? Int64 else { return }
            feeds.forEach { $0.refreshMarketReference(id) }
            Task { await restoreIfNeeded() }
        }
        .applyingPostMetrics(auth) { change in
            for store in feeds {
                if let existing = store.posts.first(where:{ $0.id == change.post }) {
                    store.replace(change.apply(existing))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostUpdated)) { note in
            if let post = note.object as? PostView { feeds.forEach { $0.replace(post) } }
        }
        .campusSearchLayer(isPresented: $searching, trailingCenter: 73)
        .uniNavigationDestination(isPresented: $lookingForStudent) {
            SearchView(initialScope: .users, pushed: true).environment(auth).toolbar(.hidden, for: .tabBar)
        }
        .onChange(of: searching || lookingForStudent) { before, after in
            if before && !after { returnedFromDetail() }
        }
        .fullScreenCover(isPresented: $choosingBoard) {
            GrowthBackgroundSheet(profile: auth.profile) {}.environment(auth)
        }
        .fullScreenCover(isPresented: $firstPost) {
            ComposeSheet(firstBoard: ComposeBoard(rawValue: board), initialTags: [CampusLane.daily.title]).environment(auth)
        }
        .postPage($selectedPost, comments: discussFirst, expansion: reduced ? nil : postZoom, onReturn: returnedFromDetail)
    }

    private var reading: some View {
        ScrollViewReader { proxy in
            GeometryReader { area in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        StreamStart(atTop:$atTop).id("campus-start")
                        if let selected = ComposeBoard(rawValue: board), selected.target(auth.profile) == nil {
                            Button { choosingBoard = true } label: {
                                HStack {
                                    Label("正在浏览所有" + selected.title, systemImage: "building.columns")
                                    Spacer()
                                    Text("选择" + selected.title)
                                }.font(.footnote.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 44)
                            }.buttonStyle(TactileButton())
                        }
                        if board == "major", auth.isAuthenticated {
                            MajorStoryEntry().id(auth.authenticationRevision)
                        }
                        content
                    }.scrollTargetLayout().padding(.bottom, 20)
                }
                .background(UniColor.paper)
                .coordinateSpace(name: "campus-stream")
                .trackStream(in: area.size.height, active: tracking, revision: auth.authenticationRevision)
                .scrollIndicators(.hidden)
                .scrollPosition(id: anchor, anchor: .top)
                .refreshable { await load(reset: true) }
                .onChange(of:reselect) { _,_ in returnToTop(proxy) }
                .onReceive(NotificationCenter.default.publisher(for: .campusRepeatTab)) { note in
                    if note.object as? Int == AppTab.home.rawValue { returnToTop(proxy) }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { movement in
                    if let offset = CampusPaging.step(startX:movement.startLocation.x,dx:movement.translation.width,
                        dy:movement.translation.height,projectedX:movement.predictedEndTranslation.width) { step(offset) }
                })
            }
        }
    }

    private var boardMotion: AnyTransition {
        guard !reduced else { return .identity }
        let distance: CGFloat = movingForward ? 26 : -26
        return .asymmetric(insertion:.offset(x:distance).combined(with:.opacity),
                           removal:.offset(x:-distance).combined(with:.opacity))
    }

    private func returnToTop(_ proxy: ScrollViewProxy) {
        guard feedVisible, scene == .active else { return }
        if atTop { Task { await load(reset:true) } }
        else { withAnimation(reduced ? nil : UniMotion.change) { proxy.scrollTo("campus-start",anchor:.top) } }
    }

    private func step(_ distance: Int) {
        guard let current = boards.firstIndex(where:{ $0.0 == board }) else { return }
        let next = current + distance
        if boards.indices.contains(next) { choose(boards[next].0) }
    }

    private var tracking: Bool {
        feedVisible && boundScope == scope && board == "recommend" && feed.board == board &&
            !feed.isLoading && !feed.requiresRefresh && scene == .active &&
            auth.isAuthenticated && !auth.isSessionRecoveryPending && !searching && selectedPost == nil &&
            channelPage == nil && !schoolPanel && !auth.loginRequested && !lookingForStudent && !firstPost && !choosingBoard
    }

    private func needsIdentity(_ value: String) -> Bool {
        [FeedStore.followingBoard, "college", "major"].contains(value)
    }

    private func choose(_ value: String) {
        guard value != board else { reselect &+= 1; return }
        if needsIdentity(value) && !auth.isAuthenticated {
            pendingBoard = value
            auth.requireLogin()
        } else {
            movingForward = (boards.firstIndex(where:{ $0.0 == value }) ?? 0) > (boards.firstIndex(where:{ $0.0 == board }) ?? 0)
            withAnimation(reduced ? nil : UniMotion.change) { board = value }
            if value != "school" { Task { await restoreIfNeeded() } }
        }
    }

    @ViewBuilder
    private func streamRow(_ item: CampusStreamItem) -> some View {
        switch item {
        case .post(let post):
            PostCardView(post: post,onOpen:{ discussFirst = false; selectedPost = $0 },
                         onCircleReturn:returnedFromDetail,onDiscussion:{ discussFirst = true; selectedPost = $0 })
                .fromPost(post.id, in: reduced ? nil : postZoom)
        case .discussion(let topic, let circle):
            ChannelTopicRow(topic: topic, group: nil, streamName: circle, openGroup: {
                channelPage = ChannelPage(circle: topic.circleId, discussion: nil, author: topic.author.uid)
            }, open: {
                channelPage = ChannelPage(circle: topic.circleId, discussion: topic.id, author: topic.author.uid)
            }, update: { feed.replace($0) }, deleted: { feed.remove(discussionID: topic.id) })
                .campusSurface()
        }
    }

    @ViewBuilder
    private var content: some View {
        if boundScope != scope || auth.isRestoring || auth.isSessionRecoveryPending ||
            board != feed.board || feed.waitingForFirstPage {
            StreamOpening()
        } else if let errorMessage, feed.items.isEmpty {
            UniErrorState(errorMessage) { [target = feed] in
                Task { if feedVisible, boundScope == scope, target === feed { await target.retry() } }
            }
        } else if feed.items.isEmpty && !feed.hasMore && board == FeedStore.followingBoard {
            StreamInvitation(title:"这里还没有新动态",message:"关注同学后，就能在这里读到他们的 PO。",
                             actionTitle:"搜索同学") { lookingForStudent = true }
        } else if feed.items.isEmpty && !feed.hasMore, let selected = ComposeBoard(rawValue:board) {
            StreamInvitation(title:"这里还没有新 PO",
                             message:selected.target(auth.profile) == nil ? "选择你的\(selected.title)后，就可以在这里发帖。" : selected.name(auth.profile),
                             actionTitle:selected.target(auth.profile) == nil ? "选择\(selected.title)" : "写第一条 PO") {
                if selected.target(auth.profile) == nil { choosingBoard = true }
                else { firstPost = true }
            }
        } else if feed.items.isEmpty && !feed.hasMore {
            StreamInvitation(title:"今天的校园还很安静",message:"试着搜搜同学们分享的专业经验和校园活动。",
                             actionTitle:"搜索校园内容") { searching = true }
        } else {
            ForEach(feed.items) { item in
                streamRow(item)
                    .background {
                        if tracking {
                            GeometryReader { geo in
                                Color.clear.preference(key: StreamPositions.self,
                                                       value: [item.id: geo.frame(in: .named("campus-stream"))])
                            }
                        }
                    }
            }
            StreamFooter(feed: feed, active: feedVisible && scene == .active)
        }
    }

    private func handleChannelChange(_ event: Notification) {
        if let left = event.object as? Int64 {
            feeds.forEach { $0.recheckCircleCards(left, joined: false) }
            if channelPage?.circle == left { channelPage = nil }
        } else if let change = event.object as? ChannelStreamChange {
            switch change {
            case .joined(let id):
                recommendations.invalidateWindow(restartRanking: true)
                [following, college, major].forEach { $0.recheckCircleCards(id, joined: true) }
            case .published(let topic):
                if topic.parentId == nil { recommendations.invalidateWindow(restartRanking: true) }
            case .updated(let topic): recommendations.replace(topic)
            case .deleted(let topic):
                guard topic.parentId == nil else { return }
                feeds.forEach { $0.withdrawStreamEntry(.discussion(topic.circleId, topic.id)) }
                if channelPage?.discussion == topic.id { channelPage = nil }
            }
        } else {
            feeds.forEach { $0.remove(circleID: nil) }
        }
        Task { await restoreIfNeeded() }
    }

    private func returnedFromDetail() {
        guard boundScope == scope else { return }
        // All four in-memory boards can reference the same protected resource.
        // Only the displayed board is read now. Others recheck on selection.
        feeds.forEach { $0.returnedFromDetail() }
        detailReturn &+= 1
        Task { await restoreIfNeeded() }
    }

    private func restoreIfNeeded() async {
        guard board != "school", boundScope == scope, !auth.isRestoring, !auth.isSessionRecoveryPending,
              scene == .active, feedVisible, !feed.isLoading, feed.requiresRefresh else { return }
        await feed.refresh(board: board, preservingWindow: true)
    }

    private func load(reset: Bool) async {
        guard board != "school", boundScope == scope, scene == .active,
              !auth.isRestoring, !auth.isSessionRecoveryPending else { return }
        if reset { await feed.refresh(board: board) } else { await feed.loadMore() }
    }
}
