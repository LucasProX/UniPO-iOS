import SwiftUI
import UniPOCore
import UniPOUI

struct PublicProfileView: View {
    let uid: String
    var chat: ConversationOrigin? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var value: PublicUserProfile?
    @State private var posts: [PostView] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var followBusy = false
    // Only the requested direction is confirmed by a successful write. Counts
    // and the other student's relationship come from the next profile read.
    @State private var confirmedFollowing: Bool?
    @State private var messageBusy = false
    @State private var blockBusy = false
    @State private var followRequestID: UUID?
    @State private var messageRequestID: UUID?
    @State private var blockRequestID: UUID?
    @State private var blockConfirmation: BlockConfirmation?
    @State private var reporting = false
    @State private var followList: FollowListTarget?
    @State private var selectedPost: PostView?
    @State private var conversation: ConversationView?
    @State private var generation = 0
    private struct ProfileScope: Hashable {
        let viewer: TeamViewer
        let uid: String
    }
    @State private var boundScope: ProfileScope?
    private var viewer: TeamViewer { TeamViewer(auth) }
    private var scope: ProfileScope { ProfileScope(viewer: viewer, uid: uid) }
    /// 对方的主页称号（F15），随成长卡一起读。
    @State private var title: AchievementBadgeView?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 18) {
                    if scenePhase == .background || boundScope != scope {
                        Color.clear
                    } else if let value {
                        header(value)
                        if let loadError { errorNotice(loadError) }
                        if !value.isBlockedEitherWay {
                            ProfileGrowthSection(uid: value.profile.publicUid) { title = $0.title }
                                .padding(.horizontal, 20)
                        }
                        if value.isBlockedEitherWay {
                            Text("暂时无法查看此用户的内容").uniFont(14).foregroundStyle(UniColor.secondary)
                        } else if loading && posts.isEmpty {
                            UniLoadingState("正在加载作品…")
                        } else if posts.isEmpty && loadError == nil {
                            VStack(spacing: 10) {
                                Image(systemName: "square.grid.2x2").uniFont(26)
                                Text("还没有公开作品").uniFont(14)
                            }
                            .foregroundStyle(UniColor.secondary)
                            .padding(.vertical, 36)
                        } else {
                            HStack { Text("作品").uniFont(18, weight: .bold); Spacer() }
                                .padding(.horizontal, 20)
                            ForEach(posts) { post in
                                PostCardView(post: post, onOpen: { selectedPost = $0 }, onCircleReturn: recheckPosts)
                            }
                        }
                    } else if loading {
                        UniLoadingState("正在打开主页…").padding(.top, 90)
                    } else {
                        errorNotice(loadError ?? "暂时无法打开此主页").padding(.top, 90)
                    }
                }
                .padding(.bottom, 28)
            }
            .background(UniColor.paper.ignoresSafeArea())
            .refreshable { await load() }
            .navigationTitle("个人主页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if chat != nil {
                    UniTopItem(placement: .topBarLeading) {
                        UniBarButton(.back) { dismiss() }
                            .accessibilityIdentifier("chat.profile.back")
                    }
                }
                if let value, boundScope == scope, !value.mine {
                    UniTopItem(placement: .topBarTrailing) {
                        UniMenu {
                            UniMenuOption("举报", systemImage: "exclamationmark.bubble") {
                                if auth.isAuthenticated { reporting = true } else { auth.requireLogin() }
                            }
                            if value.blocked {
                                UniMenuOption("取消拉黑", systemImage: "person.crop.circle.badge.checkmark") {
                                    requestBlockChange(blocked: false)
                                }
                            } else if !value.blockedBy {
                                UniMenuOption("拉黑", systemImage: "hand.raised", role: .destructive) {
                                    requestBlockChange(blocked: true)
                                }
                            }
                        } label: {
                            UniBarGlyph(.more)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("更多用户操作")
                        .disabled(blockBusy || followBusy)
                    }
                }
                if chat == nil {
                    UniTopItem(placement: .topBarTrailing) { UniBarButton(.close) { dismiss() } }
                }
            }
            .fullScreenCover(item: $followList) { target in
                FollowListView(target: target).environment(auth)
            }
            .fullScreenCover(isPresented: $reporting) {
                if let value { ReportSheet(uid: value.profile.publicUid, name: value.profile.nickname) }
                else { CampusPageUnavailable("暂时无法查看该用户") }
            }
            .task(id: scope) {
                guard !Task.isCancelled else { return }
                if boundScope != scope {
                    clearRestrictedContent()
                    boundScope = scope
                    reporting = false
                    blockBusy = false
                    blockRequestID = nil
                    blockConfirmation = nil
                    actionError = nil
                    loadError = nil
                    value = nil
                }
                await load()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await load() } }
                if phase == .background {
                    generation += 1
                    messageRequestID = nil
                    messageBusy = false
                    blockConfirmation = nil
                    posts = []
                    title = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoRelationshipsChanged)) { note in
                if let event = note.object as? CampusBlockChange,
                   event.blocked, event.uid == uid, event.revision == auth.authenticationRevision {
                    value = nil
                    clearRestrictedContent()
                }
                if !followBusy && !blockBusy { Task { await load() } }
            }
            .postPage($selectedPost, onReturn: recheckPosts)
            .fullScreenCover(item: $conversation) { MessagesView(initialConversation: $0).environment(auth) }
            .fullScreenCover(isPresented: Binding(
                get: { auth.loginRequested }, set: { auth.loginRequested = $0 }
            )) { LoginView().environment(auth) }
            .uniAlert("操作未完成", isPresented: Binding(
                get: { actionError != nil }, set: { if !$0 { actionError = nil } }
            )) { Button("知道了", role: .cancel) {} } message: { Text(actionError ?? "") }
            .uniConfirmationDialog(
                blockConfirmation?.title ?? "",
                isPresented: Binding(
                    get: { blockConfirmation != nil },
                    set: { if !$0 { blockConfirmation = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let action = blockConfirmation {
                    Button(action.confirmationTitle, role: action.blocked ? .destructive : nil) {
                        blockConfirmation = nil
                        Task { await changeBlock(blocked: action.blocked) }
                    }
                    Button("取消", role: .cancel) { blockConfirmation = nil }
                }
            } message: {
                Text(blockConfirmation?.message ?? "")
            }
        }
    }

    private func header(_ value: PublicUserProfile) -> some View {
        let user = value.profile
        let stacked = type.isAccessibilitySize
        let identity = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                               : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        let actions = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 20) {
            identity {
                UniAvatar(url: user.avatarUrl, name: user.nickname, size: 76, shape: .circle)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: UniColor.blue.opacity(0.16), radius: 14, y: 6)
                VStack(alignment: .leading, spacing: 6) {
                    Text(user.nickname).uniFont(27, weight: .bold).foregroundStyle(UniColor.ink)
                    if !value.isBlockedEitherWay {
                        StudentMarks(uid: user.publicUid, level: true, expanded: true)
                    }
                    if let title, !value.isBlockedEitherWay { BadgeTitleChip(badge: title) }
                    Text("UID \(user.publicUid)")
                        .uniFont(11, weight: .medium, design: .monospaced).foregroundStyle(UniColor.secondary)
                    if user.showGrade != false, let grade = clean(user.grade) {
                        Text(grade).uniFont(12, weight: .semibold).foregroundStyle(UniColor.secondary)
                    }
                    let schoolInfo = [clean(user.college), clean(user.major)].compactMap { $0 }.joined(separator: " · ")
                    if !schoolInfo.isEmpty { Text(schoolInfo).uniFont(11, weight: .semibold).foregroundStyle(UniColor.secondary) }
                }
                .studentPlates(value.isBlockedEitherWay ? [] : [user.publicUid])
                if !stacked { Spacer(minLength: 0) }
            }
            if !value.isBlockedEitherWay {
                if let bio = clean(user.bio) { Text(bio).uniFont(13).foregroundStyle(UniColor.inkSoft).lineSpacing(4) }
                HStack(spacing: 0) {
                    Button { followList = FollowListTarget(uid: value.profile.publicUid, kind: .following) } label: {
                        statistic(value.stats.following, "关注").contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { followList = FollowListTarget(uid: value.profile.publicUid, kind: .followers) } label: {
                        statistic(confirmedFollowing == nil ? value.stats.followers : nil, "粉丝")
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    statistic(value.stats.posts, "作品")
                }
                .padding(.vertical, 13)
                .background(UniColor.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: UniRadius.card))
                .disabled(blockBusy)
            }
            if !value.mine && !value.isBlockedEitherWay {
                let following = confirmedFollowing ?? value.following
                let relationship = FollowRelationship(following: following,
                    followedBy: confirmedFollowing == nil && value.followedBy == true)
                actions {
                    Button { Task { await toggleFollow(from: following) } } label: {
                        SocialFollowLabel(title: relationship.title, following: following,
                                          busy: followBusy, wide: true)
                    }
                    .buttonStyle(TactileButton(scale: 0.97, preserveBusyLabel: true))
                    .disabled(followBusy || blockBusy || value.isBlockedEitherWay || user.statusIsUnavailable)
                    .accessibilityLabel(relationship.title)
                    .accessibilityIdentifier("profile.follow")
                    Button { Task { await startMessage() } } label: {
                        HStack(spacing: 7) {
                            if messageBusy { UniBusy() } else { Image(systemName: "bubble.left.and.bubble.right") }
                            Text("私信")
                        }
                        .uniFont(14, weight: .semibold).foregroundStyle(UniColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(UniColor.surface.opacity(0.9), in: Capsule())
                    }
                    .buttonStyle(.plain)
                        .accessibilityIdentifier("chat.profile.message")
                    .disabled(messageBusy || blockBusy || value.isBlockedEitherWay || user.statusIsUnavailable)
                }
            }
        }
        .padding(20)
        .background { ProfileBackdrop(url: value.isBlockedEitherWay ? nil : user.backgroundUrl) }
    }

    private func statistic(_ count: Int?, _ title: String) -> some View {
        VStack(spacing: 3) {
            if let count {
                Text("\(count)").uniFont(20, weight: .bold).monospacedDigit().foregroundStyle(UniColor.ink)
                    .contentTransition(reduced ? .identity : .numericText(value: Double(count)))
                    .animation(reduced ? nil : UniMotion.change, value: count)
            } else {
                Text("—").uniFont(20, weight: .bold).foregroundStyle(UniColor.secondary)
                    .accessibilityLabel("等待刷新")
            }
            Text(title).uniFont(10, weight: .semibold).foregroundStyle(UniColor.secondary)
        }.frame(maxWidth: .infinity)
    }

    private func clean(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, !text.hasPrefix("未设置") else { return nil }
        return text
    }

    private func errorNotice(_ message: String) -> some View {
        VStack(spacing: 12) {
            Text(message).uniFont(14).foregroundStyle(UniColor.secondary)
            Button("重新加载") { Task { await load() } }.foregroundStyle(UniColor.blue)
        }.frame(maxWidth: .infinity).padding(20)
    }

    private func clearRestrictedContent() {
        generation += 1
        confirmedFollowing = nil
        messageRequestID = nil
        messageBusy = false
        followRequestID = nil
        followBusy = false
        selectedPost = nil
        conversation = nil
        followList = nil
        posts = []
        title = nil
    }

    private func recheckPosts() {
        guard boundScope == scope, value?.isBlockedEitherWay == false,
              posts.contains(where: { $0.attachment?.requiresPreviewRefresh == true }) else { return }
        generation += 1
        for index in posts.indices where posts[index].attachment?.requiresPreviewRefresh == true {
            posts[index].attachment = nil
        }
        Task { await load() }
    }

    @MainActor private func load() async {
        guard scenePhase == .active, !Task.isCancelled, boundScope == scope else { return }
        generation += 1
        let currentGeneration = generation
        let owner = viewer
        loading = true
        loadError = nil
        defer { if generation == currentGeneration { loading = false } }
        do {
            let result = try await APIClient.shared.publicProfile(uid: uid)
            guard !Task.isCancelled, generation == currentGeneration, owner == viewer else { return }
            guard result.profile.publicUid == uid else { throw URLError(.cannotParseResponse) }
            value = result
            confirmedFollowing = nil
            if result.isBlockedEitherWay { loading = false; clearRestrictedContent() }
            else {
                let loaded = try await APIClient.shared.publicPosts(uid: uid)
                guard !Task.isCancelled, generation == currentGeneration, owner == viewer else { return }
                posts = loaded
            }
        } catch {
            guard !Task.isCancelled, generation == currentGeneration, owner == viewer else { return }
            if teamNeedsReview(error) { value = nil; loading = false; clearRestrictedContent() }
            if let confirmedFollowing {
                loadError = confirmedFollowing ? "已关注，粉丝数等待刷新" : "已取消关注，粉丝数等待刷新"
            } else {
                loadError = (error as? LocalizedError)?.errorDescription ?? "主页加载失败"
            }
        }
    }

    @MainActor private func toggleFollow(from following: Bool) async {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        guard let current = value, boundScope == scope, scenePhase == .active,
              !current.mine, !followBusy, !blockBusy, !current.isBlockedEitherWay,
              current.profile.publicUid == uid, !current.profile.statusIsUnavailable,
              (confirmedFollowing ?? current.following) == following else { return }
        let owner = viewer
        let requestID = UUID()
        followRequestID = requestID
        followBusy = true
        defer {
            if followRequestID == requestID {
                followBusy = false
                followRequestID = nil
            }
        }
        do {
            let accepted = try await APIClient.shared.setFollowing(uid: uid, following: !following)
            guard owner == viewer, boundScope == scope, followRequestID == requestID,
                  value?.profile.id == current.profile.id, value?.isBlockedEitherWay == false else { return }
            guard accepted else { throw URLError(.cannotParseResponse) }
            // A pull-to-refresh started before this write cannot roll it back.
            generation += 1
            loading = false
            confirmedFollowing = !following
            NotificationCenter.default.post(name: .unipoRelationshipsChanged, object: nil)
            await load()
        } catch {
            guard owner == viewer, followRequestID == requestID else { return }
            actionError = (error as? LocalizedError)?.errorDescription ?? "关注状态更新失败"
        }
    }

    private func startMessage() async {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        guard !messageBusy, !blockBusy, scenePhase == .active, boundScope == scope,
              let value, !value.mine, !value.isBlockedEitherWay else { return }
        // The presenting transcript still owns the draft, offset and receipts.
        if case .direct(_)? = chat, value.profile.publicUid == uid {
            dismiss()
            return
        }
        let owner = viewer
        let requestID = UUID()
        messageRequestID = requestID
        messageBusy = true
        defer {
            if messageRequestID == requestID {
                messageBusy = false
                messageRequestID = nil
            }
        }
        do {
            let result: ConversationView
            if case .group(let group)? = chat {
                result = try await APIClient.shared.createConversation(peerUid: uid, source: .group(group))
            } else {
                result = try await APIClient.shared.createConversation(peerUid: uid)
            }
            guard owner == viewer, messageRequestID == requestID, scenePhase == .active,
                  !blockBusy, self.value?.isBlockedEitherWay == false else { return }
            guard result.peer.uid == uid else { throw URLError(.cannotParseResponse) }
            conversation = result
        } catch {
            guard owner == viewer, messageRequestID == requestID else { return }
            actionError = (error as? LocalizedError)?.errorDescription ?? "暂时无法发起私信"
        }
    }

    private func requestBlockChange(blocked: Bool) {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        guard let value, !value.mine, value.canManageBlock, !blockBusy, !followBusy else { return }
        guard blocked ? (!value.blocked && !value.blockedBy) : value.blocked else { return }
        blockConfirmation = BlockConfirmation(blocked: blocked)
    }

    private func changeBlock(blocked: Bool) async {
        guard auth.isAuthenticated, let current = value, !current.mine, current.canManageBlock, !blockBusy else { return }
        guard blocked ? (!current.blocked && !current.blockedBy) : current.blocked else { return }
        guard boundScope == scope, !followBusy else { return }
        let owner = viewer
        let requestID = UUID()
        blockRequestID = requestID
        blockBusy = true
        defer {
            if blockRequestID == requestID {
                blockBusy = false
                blockRequestID = nil
            }
        }
        do {
            let blockStatus = try await APIClient.shared.setBlocked(uid: uid, blocked: blocked)
            guard owner == viewer,
                  blockRequestID == requestID else { return }
            CampusBlockChange(uid: uid, blocked: blockStatus.isBlockedEitherWay, revision: owner.revision).notify()
            generation += 1
            value = current.applying(blockStatus: blockStatus)
            loadError = nil
            if blockStatus.isBlockedEitherWay {
                loading = false
                clearRestrictedContent()
            } else {
                posts = []
                await load()
            }
            guard owner == viewer, blockRequestID == requestID else { return }
        } catch {
            guard owner == viewer, blockRequestID == requestID else { return }
            actionError = (error as? LocalizedError)?.errorDescription ?? "拉黑状态更新失败"
        }
    }
}

private struct BlockConfirmation {
    let blocked: Bool

    var title: String { blocked ? "拉黑此用户？" : "取消拉黑？" }
    var confirmationTitle: String { blocked ? "拉黑" : "取消拉黑" }
    var message: String {
        blocked ? "拉黑后，双方将无法查看彼此的内容或发送私信。" : "取消后，双方可重新查看彼此的内容并发送私信。"
    }
}

private extension UserProfile {
    var statusIsUnavailable: Bool { status.map { $0 != "active" } ?? false }
}
