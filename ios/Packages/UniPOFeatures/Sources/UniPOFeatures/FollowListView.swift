import SwiftUI
import UniPOCore
import UniPOUI

enum FollowListKind: String, Identifiable {
    case following, followers
    var id: String { rawValue }
    var title: String { self == .following ? "关注" : "粉丝" }
}

struct FollowListTarget: Identifiable, Hashable {
    let uid: String
    let kind: FollowListKind
    var id: String { "\(uid)-\(kind.rawValue)" }
}

/// 关注 / 粉丝列表。关系状态以服务端为准：列表里的「已关注」来自 following 字段，
/// 操作后重新读取，而不是本地推断朋友关系。
struct FollowListView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let target: FollowListTarget

    @State private var users: [FollowUserView] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var busyUID: String?
    @State private var request = UUID()
    @State private var mutation: UUID?
    @State private var loadedFor: TeamViewer?
    private var viewer: TeamViewer { TeamViewer(auth) }

    var body: some View {
        NavigationStack {
            List {
                if phase != .active || loadedFor != viewer || (isLoading && users.isEmpty) {
                    UniLoadingState("加载中…").listRowSeparator(.hidden)
                } else if let errorMessage, users.isEmpty {
                    UniErrorState(errorMessage) { Task { await load() } }.listRowSeparator(.hidden)
                } else if users.isEmpty {
                    UniEmptyState(icon: "person.2", title: target.kind == .following ? "还没有关注任何人" : "还没有粉丝")
                        .listRowSeparator(.hidden)
                } else {
                    if let errorMessage {
                        UniErrorState(errorMessage) { Task { await load() } }.listRowSeparator(.hidden)
                    }
                    ForEach(users) { user in row(user) }
                }
            }
            .listStyle(.plain)
            .refreshable { await load() }
            .navigationTitle(target.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarTrailing) { UniBarButton(.close) { dismiss() } }
            }
            .task(id: viewer) {
                mutation = nil
                busyUID = nil
                clear()
                await load()
            }
            .onChange(of: phase) { _, next in
                if next == .active { Task { await load() } }
                else { clear() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoRelationshipsChanged)) { _ in
                guard busyUID == nil else { return }
                clear()
                Task { await load() }
            }
        }
    }

    private func row(_ user: FollowUserView) -> some View {
        FollowUserRow(user: user, followTitle: target.kind == .followers ? "回关" : "关注",
                      isBusy: busyUID == user.publicUid, isDisabled: busyUID != nil) {
            Task { await toggle(user) }
        }
    }

    private func clear() {
        request = UUID()
        loadedFor = nil
        users = []
        errorMessage = nil
    }

    @MainActor private func load() async {
        guard phase == .active, !Task.isCancelled else { return }
        let owner = viewer
        let token = UUID()
        request = token
        isLoading = true
        errorMessage = nil
        defer { if request == token { isLoading = false } }
        do {
            let result = target.kind == .following
                ? try await APIClient.shared.following(uid: target.uid)
                : try await APIClient.shared.followers(uid: target.uid)
            guard !Task.isCancelled, request == token, phase == .active, owner == viewer else { return }
            users = result
            loadedFor = owner
        } catch {
            guard !Task.isCancelled, request == token, phase == .active, owner == viewer else { return }
            if teamNeedsReview(error) { users = [] }
            loadedFor = owner
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "列表加载失败，请重试"
        }
    }

    @MainActor private func toggle(_ user: FollowUserView) async {
        guard busyUID == nil, phase == .active, viewer == loadedFor, users.contains(user) else { return }
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        let owner = viewer
        let token = UUID()
        mutation = token
        busyUID = user.publicUid
        defer { if mutation == token { busyUID = nil; mutation = nil } }
        do {
            try await APIClient.shared.setFollowing(uid: user.publicUid, following: !user.following)
            guard !Task.isCancelled, mutation == token, owner == viewer else { return }
            NotificationCenter.default.post(name: .unipoRelationshipsChanged, object: nil)
            await load()
        } catch {
            guard !Task.isCancelled, mutation == token, owner == viewer, phase == .active else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "操作失败，请重试"
        }
    }
}

/// 关注列表、粉丝列表和搜索结果共用的一行：头像 + 昵称进主页，右侧关注按钮（本人不显示）。
struct FollowUserRow: View {
    @Environment(AuthStore.self) private var auth
    let user: FollowUserView
    var followTitle = "关注"
    var isBusy = false
    var isDisabled = false
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            UserProfileLink(uid: user.publicUid, name: user.nickname) {
                HStack(spacing: 12) {
                    UniAvatar(url: user.avatarUrl, name: user.nickname, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(user.nickname)
                            .uniFont(15, weight: .bold)
                            .foregroundStyle(UniColor.ink)
                            .lineLimit(1)
                        let detail = [user.grade, user.major ?? user.college].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }.joined(separator: " · ")
                        Text(detail.isEmpty ? ((user.level ?? 0)>0 ? "Lv.\(user.level ?? 1) \(user.levelTitle ?? "")" : "同校同学") : detail)
                            .uniFont(11, weight: .semibold)
                            .foregroundStyle(UniColor.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            Spacer(minLength: 8)
            if user.publicUid != auth.profile?.publicUid {
                Button(action: onToggle) {
                    Group {
                        if isBusy { UniBusy() }
                        else { Text(user.following ? "已关注" : followTitle) }
                    }
                    .uniFont(12, weight: .semibold)
                    .foregroundStyle(user.following ? UniColor.ink : UniColor.actionInk)
                    .frame(minWidth: 68, minHeight: 34)
                    .background(user.following ? UniColor.mist : UniColor.actionFill, in: Capsule())
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
            }
        }
        .padding(.vertical, 2)
    }
}
