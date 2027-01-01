import SwiftUI
import UniPOCore
import UniPOUI

struct CardRecipients: View {
    let card: CampusCard
    let complete: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var list: [ConversationView] = []
    @State private var groups = CommunityList<CampusRoom>()
    @State private var toGroup = false
    @State private var groupTarget: CampusRoom?
    @State private var cursor: String?
    @State private var cursors = Set<String>()
    @State private var fetched = false
    @State private var restart = false
    @State private var query = ""
    @State private var pending: ConversationView?
    @State private var working = false
    @State private var issue: String?
    @State private var sent: String?
    @State private var key = UUID().uuidString
    @State private var initialOwner: String?
    private var owner: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }
    private var current: Bool {
        initialOwner == owner && auth.isAuthenticated && !auth.isSessionRecoveryPending
    }

    var body: some View {
        NavigationStack {
            UniDirectory {
                UniChoiceBar("发送到", selection: $toGroup, [(false, "私信"), (true, "群聊")])
                if let issue { Text(issue).font(.footnote).foregroundStyle(UniColor.danger) }
                if toGroup { rooms }
                else { conversations }
                if working { UniBusy() }
            }
            .uniSearchBar(text: $query, prompt: "在已加载的会话中查找")
            .disabled(working || !current)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let sent {
                    Label("已发送给" + sent, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium)).foregroundStyle(ExchangeColor.green)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(UniColor.surface)
                        .transition(reduced ? .identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduced ? nil : UniMotion.change, value: sent)
            .sensoryFeedback(.success, trigger: sent) { _, next in next != nil }
            .navigationTitle("发给同学").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { dismiss() } } }
            .uniAlert("发送给\(pending?.peer.nickname ?? "")？",
                   isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                   presenting: pending) { item in
                Button("发送") { Task { await send(item) } }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("「" + card.title + "」\n只发送标题和校园链接，查看原文仍需权限。")
            }
            .uniConfirmationDialog("发送给「\(groupTarget?.title ?? "")」？",
                                isPresented:Binding(get:{ groupTarget != nil },set:{ if !$0 { groupTarget = nil } }),
                                titleVisibility:.visible,presenting:groupTarget) { room in
                Button("发到群里") { Task { await sendToGroup(room) } }
            } message: { room in
                Text("「\(card.title)」的标题和校园链接将对群内 \(room.memberCount) 位同学可见，打开详情仍需原有权限。")
            }
            .task {
                if initialOwner == nil { initialOwner = owner }
                if !fetched { await fetch() }
            }
            .task(id:toGroup) {
                if toGroup && current && !groups.fetched {
                    await groups.reload { try await APIClient.shared.campusGroups(cursor:$0) }
                } else if !toGroup && !fetched && current {
                    await fetch()
                }
            }
        }
        .onChange(of: owner) { _, _ in
            pending = nil
            groupTarget = nil
            sent = nil
            query = ""
            list = []
            cursor = nil
            cursors.removeAll()
            fetched = false
            groups = CommunityList<CampusRoom>()
            dismiss()
        }
        .onChange(of: toGroup) { _, _ in sent = nil; issue = nil; query = "" }
    }

    @ViewBuilder private var rooms: some View {
        let matches = groups.rows.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
        if !groups.rows.isEmpty && matches.isEmpty { noMatches }
        ForEach(matches) { group in
            Button { groupTarget = group } label: {
                HStack {
                    RoomIcon(theme: group.theme, size: 40, avatarURL: group.avatarUrl)
                    Text(group.title).foregroundStyle(.primary).lineLimit(size.isAccessibilitySize ? nil : 2)
                    Spacer()
                    Text("\(group.memberCount) 人").font(.caption).foregroundStyle(.secondary)
                }.frame(minHeight: 44)
            }
        }
        RoomListTail(list: groups, empty: "还未加入群聊") { more in
            guard current else { return }
            await groups.reload(more: more) { try await APIClient.shared.campusGroups(cursor: $0) }
        }
    }

    @ViewBuilder private var conversations: some View {
        if list.isEmpty && fetched && !working && issue == nil {
            UniFeedback("暂时没有会话", systemImage: "bubble.left.and.bubble.right")
        }
        let matches = list.filter { query.isEmpty || $0.peer.nickname.localizedCaseInsensitiveContains(query) }
        if !list.isEmpty && matches.isEmpty { noMatches }
        ForEach(matches) { item in
            Button { pending = item } label: {
                HStack(spacing: 12) {
                    UniAvatar(url: item.peer.avatarUrl, name: item.peer.nickname, size: 40, shape: .circle)
                    Text(item.peer.nickname).font(.body.weight(.medium)).foregroundStyle(.primary)
                }.frame(minHeight: 44)
            }
        }
        if restart || issue != nil {
            Button(restart ? "从头刷新" : "重新加载") { Task { await fetch() } }
        } else if cursor != nil {
            Button("加载更多") { Task { await fetch() } }
        }
    }

    private var noMatches: some View {
        UniEmptyState(icon: "magnifyingglass", title: "已加载的会话里没有匹配项", actionTitle: "清空关键词") {
            query = ""
        }
    }

    private func sendToGroup(_ room: CampusRoom) async {
        guard !working, current, room.role.active else { return }
        let session = auth.authenticationRevision
        working = true
        issue = nil
        sent = nil
        defer { working = false }
        do {
            let detail = try await APIClient.shared.groupDetail(room.id)
            guard current, session == auth.authenticationRevision else { return }
            guard detail.joined, detail.canSend else { throw ToolIssue("当前无法向该群发消息") }
            _ = try await APIClient.shared.groupSend(room.id, text: card.message, clientKey: key + "-" + String(room.id),
                                                     expectedRevision: session)
            guard current, session == auth.authenticationRevision else { return }
            key = UUID().uuidString
            sent = room.title
            campusRoomChanged()
            complete()
        } catch { if current, session == auth.authenticationRevision { issue = error.localizedDescription } }
    }

    private func fetch() async {
        guard !working, current else { return }
        let session = auth.authenticationRevision
        working = true
        issue = nil
        defer { working = false }
        do {
            let requested = restart ? nil : cursor
            let page = try await APIClient.shared.conversationPage(cursor: requested)
            guard !Task.isCancelled, current, session == auth.authenticationRevision else { return }
            if page.hasMore {
                guard let token = page.nextCursor, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      requested == nil || !cursors.contains(token) else {
                    restart = true
                    throw ToolIssue("后续会话已变化，请从头刷新。")
                }
            }
            if requested == nil { list = []; cursors.removeAll() }
            var known = Set(list.map(\.id))
            list += page.items.filter { known.insert($0.id).inserted }
            cursor = page.hasMore ? page.nextCursor : nil
            if let cursor { cursors.insert(cursor) }
            fetched = true
            restart = false
        } catch { if current, !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func send(_ dialog: ConversationView) async {
        guard !working, current else { return }
        let session = auth.authenticationRevision
        working = true
        issue = nil
        sent = nil
        defer { working = false }
        do {
            _ = try await APIClient.shared.sendMessage(conversationId: dialog.id, content: card.message,
                                                       clientMessageId: key + "-" + String(dialog.id), expectedRevision: session)
            guard !Task.isCancelled, current, session == auth.authenticationRevision else { return }
            key = UUID().uuidString
            sent = dialog.peer.nickname
            complete()
        } catch { if current, !Task.isCancelled { issue = error.localizedDescription } }
    }
}

struct CampusMessageCard: View {
    let card: CampusCard
    @Binding var route: CampusDestination?
    @Environment(\.dynamicTypeSize) private var size

    // Shared messages carry a label and title, not a live image or a price.
    private var artwork: (symbol: String, tone: UniInsetAccent) {
        switch card.target {
        case .post: return ("text.bubble.fill", .graphite)
        case .market: return ("bag.fill", .peach)
        case .group: return ("person.2.fill", .aqua)
        case .channel: return ("circle.grid.2x2.fill", .graphite)
        case .discussion: return ("bubble.left.and.bubble.right.fill", .graphite)
        case .guide: return ("book.closed.fill", .graphite)
        case .practice: return ("target", .aqua)
        case .activity: return ("calendar", .peach)
        case .entry: return ("map.fill", .aqua)
        case .bulletin: return ("megaphone.fill", .sun)
        default: return ("link", .neutral)
        }
    }

    var body: some View {
        Button { route = .link(card.target) } label: {
            PostLinkCardLabel(symbol: artwork.symbol, kind: "同学分享 · " + card.label,
                              title: card.title, tone: artwork.tone, titleLines: 3)
                .frame(maxWidth: size.isAccessibilitySize ? .infinity : 290, alignment: .leading)
        }
        .buttonStyle(TactileButton(scale: 0.985))
        .accessibilityHint("查看分享的内容")
    }
}
