import SwiftUI
import UniPOCore
import UniPOUI

/// 会话混排，群名册独立打开。私信详情独占页面。
struct InboxView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.campusContentVisible) private var paneVisible
    @Environment(\.scenePhase) private var phase
    let initialConversationId: Int64?
    var reactions = 0
    var alerts = 0
    var groups = GroupCounter.empty
    var newFollowers = 0
    @State private var contacts:ContactLane?
    @State private var directory: RoomDirectoryPage?
    var onThreadChange: (Bool) -> Void = { _ in }

    @State private var section: Section = .messages
    @State private var menu: InboxMenuSession?
    @State private var inDetail = false
    // Only this viewer's filter survives a visit to a different section.
    @State private var unreadViewer: TeamViewer?

    private var showsInbox: Bool {
        paneVisible && phase == .active && contacts == nil && directory == nil &&
            auth.isAuthenticated && !auth.isSessionRecoveryPending
    }

    enum Section: String, CaseIterable, Identifiable {
        case messages = "会话"
        case notices = "赞和评论"
        case system = "通知"
        var id: String { rawValue }
    }

    var body: some View {
        // A section change replaces the list inside one navigation root. Two
        // interchangeable stacks can miss the new root's appearance callbacks.
        MessagesView(initialConversationId: initialConversationId, embedded: true,
                     header: header, section: section, refreshNotices: showsInbox,
                     unreadViewer: $unreadViewer, onThreadChange: { shown in
                         inDetail = shown
                         if shown { menu = nil }
                         onThreadChange(shown || menu != nil)
                     })
        .background(UniColor.surface)
        .allowsHitTesting(menu == nil)
        .accessibilityHidden(menu != nil)
        .overlay {
            if let menu, menu.owner == TeamViewer(auth) {
                InboxActions(origin: menu.origin, followers: newFollowers, invitations: groups.invitations) { pick in
                    guard self.menu?.id == menu.id else { return }
                    self.menu = nil
                    guard menu.owner == TeamViewer(auth), paneVisible, phase == .active, !inDetail,
                          !auth.isSessionRecoveryPending else { return }
                    switch pick {
                    case .friends: contacts = .friends
                    case .followers: contacts = .followers
                    case .create: directory = .create
                    case .discover: directory = .discover
                    case .invited: directory = .invited
                    case nil: break
                    }
                }
                .id(menu.id)
            }
        }
        .onChange(of: menu != nil) { _, active in onThreadChange(inDetail || active) }
        .onChange(of: paneVisible && phase == .active) { _, active in if !active { menu = nil } }
        .fullScreenCover(item:$contacts) { target in
            SchoolSheet { CampusGate { StudentDirectory(target) } }.environment(auth)
        }
        .fullScreenCover(item:$directory) { page in
            SchoolSheet { CampusGate { CampusGroupDirectory(initial:page) } }.environment(auth)
        }
        .onChange(of: initialConversationId) { _, id in if id != nil { section = .messages } }
        .onChange(of: TeamViewer(auth)) { _, viewer in
            menu = nil
            if unreadViewer != viewer { unreadViewer = nil }
        }
    }

    private var header: InboxHeader {
        InboxHeader(section:$section, contacts:$contacts, directory:$directory, reactions:reactions,
                    alerts:alerts, groups:groups, newFollowers:newFollowers) { origin in
            guard paneVisible, !inDetail, menu == nil else { return }
            menu = InboxMenuSession(origin: origin, owner: TeamViewer(auth))
        }
    }
}

/// Keep the header inside the navigation root so a push or a cancelled back
/// gesture moves the header and its list together.
struct InboxHeader: View {
    @Binding var section: InboxView.Section
    @Binding var contacts: ContactLane?
    @Binding var directory: RoomDirectoryPage?
    let reactions: Int
    let alerts: Int
    let groups: GroupCounter
    let newFollowers: Int
    let showActions: (CGPoint) -> Void
    @State private var actionOrigin = CGPoint.zero
    @Environment(\.dynamicTypeSize) private var typeSize


    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing:4) {
                Text("消息").uniFont(23,weight:.bold).lineLimit(1).layoutPriority(1)
                Spacer(minLength:0)
                Button {
                    contacts=newFollowers>0 ? .followers : .friends
                } label: {
                    Image(systemName:"person.crop.rectangle").font(.title3).frame(width:44,height:44)
                        .overlay(alignment:.topTrailing) {
                            if newFollowers>0 { RoomUnread(count:newFollowers) }
                        }
                }.accessibilityLabel("同校联系人").foregroundStyle(.primary)
                Button {
                    directory = groups.invitations > 0 ? .invited : .mine
                } label: {
                    HStack(spacing:5) {
                        ViewThatFits(in: .horizontal) {
                            Label("群聊",systemImage:"person.2").fixedSize()
                            Image(systemName:"person.2").accessibilityLabel("群聊")
                        }
                        let count = groups.invitations + groups.applications
                        if count > 0 { RoomUnread(count:count) }
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight:44)
                    .padding(.horizontal,typeSize.isAccessibilitySize ? 3 : 10)
                    .frame(minWidth:44).contentShape(Rectangle())
                }.foregroundStyle(.primary)
                Button { showActions(actionOrigin) } label: {
                    InboxActionGlyph(open: false)
                }
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { actionOrigin = $0 }
                .buttonStyle(TactileButton())
                .accessibilityLabel("联系人与群聊操作")
                .accessibilityIdentifier("inbox.actions.open")
            }
            ViewThatFits(in:.horizontal) {
                categories
                ScrollView(.horizontal,showsIndicators:false) { categories }
            }
        }
        .padding(.horizontal, typeSize.isAccessibilitySize ? 12 : 18)
        .padding(.top, 1)
        .padding(.bottom, 3)
    }

    private var categories: some View {
        HStack(spacing:23) {
            ForEach(InboxView.Section.allCases) { page in
                let count = page == .notices ? reactions : (page == .system ? alerts : 0)
                let selected = section == page
                Button {
                    guard !selected else { return }
                    section = page
                } label: {
                    HStack(spacing:5) {
                        Text(page.rawValue)
                            .uniFont(17, weight:selected ? .bold : .medium)
                            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                            .fixedSize()
                        if count > 0 { RoomUnread(count:count) }
                    }
                    .padding(.bottom,5)
                    .frame(minWidth:44,minHeight:44)
                    .uniTabMark(selected)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.94))
                .accessibilityIdentifier("inbox.category." + page.rawValue)
                .accessibilityLabel(page.rawValue)
                .accessibilityValue(count > 0 ? "\(count) 条未读" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.uniTabRail(width: 20, bottom: 3).fixedSize(horizontal:true,vertical:false)
    }
}

/// 别人对我的 PO 和评论的点赞、收藏、评论、回复。
struct InteractionNoticesView: View {
    let badge: Int?
    var onPageChange: (Bool) -> Void = { _ in }
    @Environment(AuthStore.self) private var auth
    @State private var notices: [InteractionNoticeView] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedPost: PostView?
    @State private var focused: Int64?
    @State private var onlyUnread = false
    @State private var generation = UUID()
    @State private var reading = Set<String>()
    private var unread: [InteractionNoticeView] { notices.filter { $0.unread == true } }
    private var refreshKey: String? {
        guard let badge, selectedPost == nil else { return nil }
        return "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(badge)"
    }

    var body: some View {
        List {
            if !notices.isEmpty {
                HStack(spacing: 14) {
                    Button(onlyUnread ? "显示全部" : "未读 \(unread.count)") { onlyUnread.toggle() }
                    Spacer()
                    Text("最近 50 条").foregroundStyle(.secondary)
                    Button("全部已读") {
                        let batch = unread
                        Task { await mark(batch) }
                    }.disabled(unread.isEmpty || !reading.isEmpty)
                }.font(.footnote.weight(.medium)).buttonStyle(.borderless).listRowBackground(Color.clear)
                if let errorMessage {
                    Button(errorMessage + " 重试") { Task { await load() } }.font(.caption).foregroundStyle(UniColor.danger)
                }
            }
            if isLoading && notices.isEmpty {
                UniLoadingState("加载互动…").listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else if let errorMessage, notices.isEmpty {
                UniErrorState(errorMessage) { Task { await load() } }
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else if notices.isEmpty {
                UniEmptyState(icon: "heart.text.square", title: "还没有互动",
                              message: "别人点赞、收藏或评论你的 PO 时会出现在这里")
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else {
                if onlyUnread && unread.isEmpty {
                    UniFeedback("暂无未读互动", systemImage: "checkmark.circle")
                }
                ForEach(onlyUnread ? unread : notices, id: \.listID) { notice in
                    row(notice)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
        .task(id: refreshKey) {
            if refreshKey != nil { await load() }
        }
        .onChange(of: auth.authenticationRevision) { _,_ in
            notices = []; selectedPost = nil; reading = []; focused = nil; onlyUnread = false
        }
        .postPage($selectedPost, highlight: focused)
        .onChange(of: selectedPost != nil, initial: true) { _, open in onPageChange(open) }
    }

    private func row(_ notice: InteractionNoticeView) -> some View {
        HStack(alignment: .top, spacing: 12) {
            UserProfileLink(uid: notice.actor.uid, name: notice.actor.nickname) {
                UniAvatar(url: notice.actor.avatarUrl, name: notice.actor.nickname, size: 42)
            }
            .frame(minWidth: 44, minHeight: 44)
            Button {
                focused = notice.highlightedComment
                selectedPost = notice.post
                if notice.unread == true { Task { await mark([notice]) } }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if notice.unread == true { Circle().fill(UniColor.danger).frame(width: 7, height: 7) }
                        Text(notice.actor.nickname)
                            .uniFont(14, weight: .bold)
                            .foregroundStyle(UniColor.ink)
                            .lineLimit(1)
                        Text(action(notice.type))
                            .uniFont(13)
                            .foregroundStyle(UniColor.secondary)
                        Spacer(minLength: 4)
                        Image(systemName: icon(notice.type))
                            .uniFont(12, weight: .semibold)
                            .foregroundStyle(UniColor.link)
                            .accessibilityHidden(true)
                    }
                    if let comment = notice.commentContent, !comment.isEmpty {
                        Text(comment)
                            .uniFont(14)
                            .foregroundStyle(UniColor.ink)
                            .lineLimit(3)
                    }
                    if let post = notice.post {
                        Text(post.title)
                            .uniFont(12, weight: .semibold)
                            .foregroundStyle(UniColor.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(UniColor.mist.opacity(0.6), in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                    }
                    Text(RelativeTime.text(from: notice.createdAt))
                        .uniFont(10, weight: .semibold)
                        .foregroundStyle(UniColor.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(notice.post == nil)
        }
        .padding(.vertical, 6)
    }

    private func load() async {
        let viewer = TeamViewer(auth)
        guard viewer.user != nil, !Task.isCancelled else { return }
        let request = UUID()
        generation = request
        isLoading = true
        errorMessage = nil
        defer { if generation == request { isLoading = false } }
        do {
            let result = try await APIClient.shared.interactionNotices()
            guard !Task.isCancelled, generation == request, viewer == TeamViewer(auth) else { return }
            notices = result
        } catch {
            guard !Task.isCancelled, generation == request, viewer == TeamViewer(auth) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "互动加载失败，请重试"
        }
    }

    private func mark(_ batch: [InteractionNoticeView]) async {
        let rows = batch.filter { !reading.contains($0.listID) && $0.unread == true }
        guard !rows.isEmpty, auth.isAuthenticated else { return }
        let keys = Set(rows.map(\.listID))
        let viewer = TeamViewer(auth)
        reading.formUnion(keys)
        defer { if viewer == TeamViewer(auth) { reading.subtract(keys) } }
        do {
            _ = try await APIClient.shared.readInteractions(rows)
            guard viewer == TeamViewer(auth) else { return }
            acknowledge(keys)
            NotificationCenter.default.post(name: .unipoNotificationsRead, object: nil)
            if isLoading, refreshKey != nil { await load() }
        } catch {
            if viewer == TeamViewer(auth) {
                errorMessage = "未能同步已读进度"
            }
        }
    }

    private func acknowledge(_ keys: Set<String>) {
        for i in notices.indices where keys.contains(notices[i].listID) { notices[i].unread = false }
    }

    private func action(_ type: String) -> String {
        switch type {
        case "like": return "赞了你的 PO"
        case "comment_like": return "赞了你的评论"
        case "favorite": return "收藏了你的 PO"
        case "comment": return "评论了你的 PO"
        case "reply": return "回复了你的评论"
        default: return "与你互动"
        }
    }

    private func icon(_ type: String) -> String {
        switch type {
        case "like", "comment_like": return "heart.fill"
        case "favorite": return "star.fill"
        case "reply": return "arrowshape.turn.up.left.fill"
        default: return "text.bubble.fill"
        }
    }

}
