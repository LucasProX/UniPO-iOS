import SwiftUI
import UniPOCore
import UniPOUI

/// F09 / U07：标签页。头部是标签名、同校帖子数和最常关联的主线任务，下面是同标签的帖子，最新在前。
/// 从帖子详情、搜索 `#标签` 进入，推入调用方的 NavigationStack。
struct TagPostsView: View {
    @Environment(AuthStore.self) private var auth
    let tag: String

    @State private var summary: TagSummary?
    @State private var list = PostPreviewList()
    private var scope: String { "\(auth.postListScope):\(tag)" }
    private var posts: [PostView] { list.page.rows }
    @State private var selectedPost: PostView?
    @State private var openedTask: TaskRef?
    @State private var composing = false
    @State private var pendingCompose = false

    var body: some View {
        if tag == LetterStamp.topic { LetterWall() } else { topic }
    }

    private var topic: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                TopicControls(tag: tag)
                TopicHelpDoor(tag: tag)
                content
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .background(UniColor.paper.ignoresSafeArea())
        .navigationTitle(tag == "表白墙" ? tag : "话题")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .modifier(PostPreviewMonitor(list: list, scope: scope) { await load(automatic: true) })
        .onChange(of: scope) { _, _ in
            summary = nil
            selectedPost = nil
            openedTask = nil
        }
        .onChange(of: auth.loginRequested) { _, requested in
            guard !requested, pendingCompose else { return }
            pendingCompose = false
            if auth.isAuthenticated { composing = true }
        }
        .postPage($selectedPost, onReturn: list.returned)
        .fullScreenCover(item: $openedTask) { ref in
            TaskDetailView(taskID: ref.id).environment(auth)
        }
        .fullScreenCover(isPresented: $composing) {
            ComposeSheet(initialTags: [tag]).environment(auth)
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostUpdated)) { note in
            if let post = note.object as? PostView { list.update(post) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("#\(tag)")
                    .uniFont(26, weight: .heavy)
                    .foregroundStyle(UniColor.ink)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button {
                    if auth.isAuthenticated { composing = true } else { pendingCompose = true; auth.requireLogin() }
                } label: {
                    Label("发一条", systemImage: "plus")
                        .uniFont(13, weight: .semibold)
                        .foregroundStyle(UniColor.actionInk)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(UniColor.selectedFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("带上这个标签发帖")
            }
            Text(summary.map { "\($0.postCount) 条 PO" } ?? " ")
                .uniFont(13, weight: .semibold)
                .foregroundStyle(UniColor.secondary)
            if let tasks = summary?.tasks, !tasks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("相关主线任务")
                        .uniFont(12, weight: .semibold)
                        .foregroundStyle(UniColor.tertiary)
                    ForEach(tasks, id: \.id) { task in
                        Button { openedTask = TaskRef(id: task.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "map").uniFont(12, weight: .semibold)
                                Text(task.title).uniFont(14, weight: .semibold).lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").uniFont(11, weight: .semibold)
                            }
                            .foregroundStyle(UniColor.blue)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var content: some View {
        if list.page.loading && posts.isEmpty {
            UniLoadingState("正在加载…").frame(maxWidth: .infinity).padding(.top, 40)
        } else if let errorMessage = list.page.error, posts.isEmpty {
            UniErrorState(errorMessage) { Task { await load() } }
        } else if posts.isEmpty {
            UniEmptyState(icon: "number", title: "还没有带这个标签的 PO", message: "发一条，做第一个分享的人")
        } else {
            ForEach(posts) { post in
                PostCardView(post: post, onOpen: { selectedPost = $0 }, onCircleReturn: list.returned)
                    .onAppear {
                        if post.id == posts.last?.id, list.page.cursor != nil { Task { await load(more: true) } }
                    }
            }
            if list.page.loading {
                UniBusy().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if let errorMessage = list.page.error {
                Button("加载失败，点此重试") { Task { await load(more: list.page.cursor != nil) } }
                    .uniFont(13, weight: .semibold)
                    .foregroundStyle(UniColor.blue)
                    .frame(maxWidth: .infinity)
                    .accessibilityHint(errorMessage)
            }
        }
    }

    private func load(automatic: Bool = false, more: Bool = false) async {
        let viewer = scope
        let ticket = list.generation
        await list.load(viewer, automatic: automatic, more: more) { cursor in
            let result: PostPage
            if cursor == nil {
                async let first = APIClient.shared.tagPosts(name: tag)
                async let head = APIClient.shared.tagSummary(name: tag)
                let (page, info) = try await (first, head)
                guard ticket == list.generation, viewer == scope, viewer == list.scope, !Task.isCancelled else {
                    throw CancellationError()
                }
                result = page
                summary = info
            } else {
                result = try await APIClient.shared.tagPosts(name: tag, cursor: cursor)
            }
            return CommunityPage(items: result.items, nextCursor: result.nextCursor,
                                 hasMore: result.hasMore, limit: result.limit)
        }
    }
}
