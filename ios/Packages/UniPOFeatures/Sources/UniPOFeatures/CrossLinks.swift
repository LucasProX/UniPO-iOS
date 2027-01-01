import SwiftUI
import UniPOCore
import UniPOUI

// 活动、帖子、成长、主页之间的联动组件。

struct PostLinkCardLabel: View {
    let symbol: String
    let kind: String
    let title: String
    let tone: UniInsetAccent
    var titleLines = 2
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 11) {
            if !size.isAccessibilitySize {
                UniInsetIcon(symbol, accent: tone, size: 40)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(kind).font(.caption.weight(.medium)).foregroundStyle(tone.ink)
                Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .lineLimit(size.isAccessibilitySize ? nil : titleLines)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
        }
        .padding(11)
        .uniInsetCard(tone, radius: 18)
        .multilineTextAlignment(.leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 活动票面与主线任务沿用已有的详情入口，标题过长时仅收起预览。
struct PostLinkChips: View {
    @Environment(AuthStore.self) private var auth
    let post: PostView
    @State private var openedActivity: ActivityRef?
    @State private var openedTask: TaskRef?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let activity = post.activity {
                chip("calendar", "校园活动", activity.title, .peach) { openedActivity = ActivityRef(id: activity.id) }
            }
            if let task = post.task {
                chip("checklist", "成长任务", task.title, .aqua) { openedTask = TaskRef(id: task.id) }
            }
        }
        .fullScreenCover(item: $openedActivity) { ref in
            NavigationStack { ActivityDetailView(activityID: ref.id) }.environment(auth)
        }
        .fullScreenCover(item: $openedTask) { ref in
            TaskDetailView(taskID: ref.id).environment(auth)
        }
    }
    private func chip(_ icon: String, _ kind: String, _ title: String, _ accent: UniInsetAccent,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PostLinkCardLabel(symbol: icon, kind: kind, title: title, tone: accent)
        }
        .buttonStyle(TactileButton(scale: 0.985))
        .accessibilityHint("打开关联的详情")
    }
}

/// 活动详情的「活动帖子」、任务详情的「同学经验」：关联到这里的同校帖子 + 发帖入口。
struct LinkedPostsSection: View {
    @Environment(AuthStore.self) private var auth
    let title: String
    let emptyText: String
    let composeTitle: String
    let link: PostLink

    @State private var posts: [PostView] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var openedPost: PostView?
    @State private var composing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .uniFont(15, weight: .bold)
                    .foregroundStyle(UniColor.ink)
                Spacer()
                Button {
                    if auth.isAuthenticated { composing = true } else { auth.requireLogin() }
                } label: {
                    Label(composeTitle, systemImage: "square.and.pencil")
                        .uniFont(12, weight: .semibold)
                        .foregroundStyle(UniColor.blue)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            if isLoading && posts.isEmpty {
                UniBusy().frame(maxWidth: .infinity).padding(.vertical, 8)
            } else if let errorMessage, posts.isEmpty {
                Text(errorMessage).uniFont(12).foregroundStyle(UniColor.secondary)
            } else if posts.isEmpty {
                Text(emptyText).uniFont(12).foregroundStyle(UniColor.tertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(posts) { post in
                        Button { openedPost = post } label: { row(post) }
                            .buttonStyle(.plain)
                        if post.id != posts.last?.id { Divider() }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous)
            .stroke(UniColor.mist.opacity(0.7), lineWidth: 1))
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostPublished)) { _ in
            Task { await load() }
        }
        .fullScreenCover(item: $openedPost) { post in
            PostDetailView(post: post).environment(auth)
        }
        .fullScreenCover(isPresented: $composing) {
            ComposeSheet(initialLink: link).environment(auth)
        }
    }

    private func row(_ post: PostView) -> some View { CompactPostRow(post: post) }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            switch link {
            case .activity(let ref): posts = try await APIClient.shared.linkedPosts(activityID: ref.id)
            case .task(let ref): posts = try await APIClient.shared.linkedPosts(taskID: ref.id)
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "帖子加载失败"
        }
        isLoading = false
    }
}

/// 主页上的成长：等级、学期、参加过的活动数、徽章、最近参加的活动。本人和访客看到的一致。
struct ProfileGrowthSection: View {
    @Environment(AuthStore.self) private var auth
    let uid: String
    /// 读到成长数据后交给主页（头部的称号用）。
    var onLoad: (PublicGrowth) -> Void = { _ in }

    @State private var growth: PublicGrowth?
    @State private var failed = false
    @State private var openedActivity: ActivityRef?
    @State private var openedBadge: AchievementBadgeView?

    var body: some View {
        Group {
            if let growth {
                content(growth)
            } else if failed {
                EmptyView()
            } else {
                UniBusy().frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .task(id: uid) { await load() }
        .fullScreenCover(item: $openedActivity) { ref in
            NavigationStack { ActivityDetailView(activityID: ref.id) }.environment(auth)
        }
        .fullScreenCover(item: $openedBadge) { badge in
            BadgeDetailSheet(badge: badge)
        }
    }

    private func content(_ growth: PublicGrowth) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if growth.level>0 { stat("Lv.\(growth.level)", growth.levelTitle ?? "等级") }
                stat("\(growth.attendedCount)", "参加活动")
                stat("\(growth.badges.count)", "徽章")
                if let term = growth.termLabel { stat(term, "当前学期") }
            }
            if !growth.badges.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(growth.badges) { badge in
                            Button { openedBadge = badge } label: {
                                Label(badge.title, systemImage: badge.icon)
                                    .uniFont(11, weight: .semibold)
                                    .foregroundStyle(UniColor.ink)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 30)
                                    .background(BadgeStyle.tint(badge.rarityLevel).opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("查看获得条件")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            if !growth.recentActivities.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("最近参加")
                        .uniFont(12, weight: .semibold)
                        .foregroundStyle(UniColor.secondary)
                        .padding(.bottom, 4)
                    ForEach(growth.recentActivities) { item in
                        Button { openedActivity = ActivityRef(id: item.id) } label: {
                            HStack(spacing: 10) {
                                Text(GrowthDate.monthDay(item.startsAt))
                                    .uniFont(11, weight: .semibold)
                                    .foregroundStyle(UniColor.tertiary)
                                    .frame(width: 52, alignment: .leading)
                                Text(item.title)
                                    .uniFont(13, weight: .semibold)
                                    .foregroundStyle(UniColor.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .uniFont(10)
                                    .foregroundStyle(UniColor.tertiary)
                            }
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous)
            .stroke(UniColor.mist.opacity(0.7), lineWidth: 1))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .uniFont(15, weight: .bold)
                .foregroundStyle(UniColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .uniFont(10, weight: .semibold)
                .foregroundStyle(UniColor.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            let loaded = try await APIClient.shared.publicGrowth(uid: uid)
            growth = loaded
            failed = false
            onLoad(loaded)
        } catch {
            failed = true
        }
    }
}

/// 一行紧凑的帖子：标题、作者、点赞、时间和首图缩略图。用于关联帖子和搜索结果。
struct CompactPostRow: View {
    let post: PostView

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            UniAvatar(url: post.author.avatarUrl, name: post.author.nickname, size: 32, shape: .circle)
            VStack(alignment: .leading, spacing: 3) {
                if post.expired == true {
                    Label("已过期，仅供回顾", systemImage: "clock.badge.exclamationmark")
                        .font(.caption.bold()).foregroundStyle(UniColor.danger)
                }
                Text(post.title)
                    .uniFont(14, weight: .semibold)
                    .foregroundStyle(UniColor.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(post.author.nickname)
                    // List 里的 Label 会把图标和文字拉开，用 HStack 排。
                    HStack(spacing: 2) { Image(systemName: "heart"); Text("\(post.likeTotal)") }
                    Text(RelativeTime.text(from: post.publishedAt ?? post.createdAt))
                }
                .uniFont(11)
                .foregroundStyle(UniColor.tertiary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let first = post.images?.first, let url = AppConfig.absoluteURL(first) {
                RemoteImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() } else { UniColor.mist }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}
