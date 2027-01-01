import SwiftUI
import UniPOCore
import UniPOUI

struct MessagesView: View {
    @State private var copied: SocialCopy?
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.campusContentVisible) private var paneVisible
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var messageSize
    @Namespace private var rows
    @State private var origin: ConversationOrigin?
    @State private var lookupSelection: (id: Int64, viewer: TeamViewer)?

    @State private var store = MessagesStore()
    // The navigation host owns startup, including an outstanding deep link.
    @State private var startup: Task<Void, Never>?
    @State private var covers = ChatCovers()
    @State private var rooms = CommunityList<CampusRoom>()
    @State private var localUnreadViewer: TeamViewer?
    @State private var searching = false
    @State private var activeRoom: Int64?
    @State private var presentingThread: Int64?
    @State private var reportTarget: ReportTarget?

    @State private var pendingOpen: Int64?
    @State private var initialSource: MessageSource?
    @State private var initialOwner: TeamViewer?
    @State private var messageDraft: UUID?
    @State private var browseDrafts = false
    @State private var route: CampusDestination?
    @State private var sourceFilter: ConversationKind?
    @State private var history: ConversationView?
    @State private var replyAnchor: ReplyAnchor?
    private let initialConversationId: Int64?
    /// 作为「消息」Tab 嵌入时不显示关闭按钮，也不自己弹登录页（RootView 统一处理）。
    private let embedded: Bool
    private let header: InboxHeader?
    private let section: InboxView.Section
    private let refreshNotices: Bool
    private let inboxUnreadViewer: Binding<TeamViewer?>?
    private let onThreadChange: ((Bool) -> Void)?

    private var unreadViewer: Binding<TeamViewer?> { inboxUnreadViewer ?? $localUnreadViewer }
    private var onlyUnread: Bool {
        auth.isAuthenticated && !auth.isSessionRecoveryPending && unreadViewer.wrappedValue == TeamViewer(auth)
    }

    private var conversations: [ConversationView] { store.conversations }
    private var selected: ConversationView? { store.selected }
    private var messages: [MessageView] { store.messages }
    private var isLoading: Bool { store.isLoading }
    private var isSending: Bool { store.isSending }
    private var identityKey: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(auth.isSessionRecoveryPending)"
    }

    init(initialConversation: ConversationView? = nil, initialConversationId: Int64? = nil, draftID: UUID? = nil,
         embedded: Bool = false, header: InboxHeader? = nil,
         section: InboxView.Section = .messages, refreshNotices: Bool = false,
         unreadViewer: Binding<TeamViewer?>? = nil,
         onThreadChange: ((Bool) -> Void)? = nil) {
        let requestedId = initialConversation?.id ?? initialConversationId
        self.initialConversationId = requestedId
        _pendingOpen = State(initialValue: requestedId)
        _messageDraft = State(initialValue: draftID)
        _initialSource = State(initialValue: initialConversation?.draftSource)
        self.embedded = embedded
        self.header = header
        self.section = section
        self.refreshNotices = refreshNotices
        self.inboxUnreadViewer = embedded ? unreadViewer : nil
        self.onThreadChange = onThreadChange
    }

    @ViewBuilder private var sectionContent: some View {
        if !auth.isAuthenticated || auth.isSessionRecoveryPending {
            signedOut
        } else if section == .notices {
            InteractionNoticesView(badge: refreshNotices ? header?.reactions : nil,
                                   onPageChange: onThreadChange ?? { _ in })
        } else if section == .system {
            NotificationsView(badge: refreshNotices ? header?.alerts : nil,
                              onPageChange: onThreadChange ?? { _ in })
        } else if store.hasVerifiedIdentity {
            list
        } else {
            UniLoadingState("正在加载会话…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if scenePhase == .background { Color(uiColor:.systemBackground) }
                else {
                    if let header { header }
                    sectionContent
                }
            }
            .navigationTitle("消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(embedded ? .hidden : .automatic, for:.navigationBar)
            .toolbar {
                if !embedded {
                    UniTopItem(placement:.cancellationAction) { UniBarButton(.close) { dismiss() } }
                }
            }
            .uniNavigationDestination(item:destination) { target in
                switch target {
                case .direct(let id):
                    if let selected, selected.id == id, store.hasVerifiedIdentity {
                        directThread(selected).conversationEntrance(target, from:origin, in:rows, still:still)
                    }
                case .group(let id):
                    CampusGroupChat(id:id).toolbar(.visible,for:.navigationBar)
                        .conversationEntrance(target, from:origin, in:rows, still:still)
                }
            }
        }
            .fullScreenCover(isPresented:$searching,onDismiss:{ Task { await bootstrap() } }) {
                SchoolSheet { InboxSearchView() }.environment(auth)
            }
            .fullScreenCover(item: $reportTarget) { target in
                ReportSheet(target: target)
            }
            .fullScreenCover(item: $route, onDismiss: { Task { await reloadRooms() } }) { $0.destination.environment(auth) }
            .onChange(of:route) { previous, next in
                guard next == nil, scenePhase == .active, let conversation = selected?.id,
                      case let .link(.market(item))? = previous else { return }
                Task { await store.refreshMarketSource(item,conversation:conversation) }
            }
            .fullScreenCover(item: $sourceFilter, onDismiss: finishLookup) { kind in
                SchoolSheet {
                    SourceInbox(type: kind.rawValue) { value in
                        lookupSelection = (value.id, TeamViewer(auth))
                        sourceFilter = nil
                    }
                }.environment(auth)
            }
            .fullScreenCover(isPresented: $browseDrafts, onDismiss:{ store.refreshDrafts() }) {
                NavigationStack {
                    ProfileDrafts(messagesOnly:true)
                        .toolbar { UniTopItem(placement:.cancellationAction) { UniBarButton(.close) { browseDrafts = false } } }
                }.environment(auth)
            }
            .fullScreenCover(item: $history) { thread in
                SchoolSheet {
                    ChatFinder(conversation:thread) { line in
                        guard selected?.id == line.conversationId, !store.isSending else { return }
                        store.quote(line)
                        history = nil
                    }
                }.environment(auth)
            }
            .onChange(of:selected?.id != nil || activeRoom != nil, initial:true) { previous, open in
                guard section == .messages else { return }
                onThreadChange?(open)
                if previous && !open && scenePhase == .active {
                    Task { await store.refreshConversationList(); await reloadRooms() }
                }
            }
            .onAppear { activateInbox() }
            .onChange(of: section, initial: true) { previous, current in
                if current == .messages { activateInbox() }
                else if previous == .messages { leaveConversations() }
            }
            .onChange(of: initialConversationId) { _, id in
                guard let id, id != selected?.id else { return }
                activeRoom = nil
                origin = nil
                lookupSelection = nil
                store.select(nil)
                initialSource = nil
                messageDraft = nil
                initialOwner = TeamViewer(auth)
                pendingOpen = id
                restartInbox()
            }
            .onChange(of: identityKey) { _, _ in
                stopInbox()
                localUnreadViewer = nil
                origin = nil
                lookupSelection = nil
                activeRoom = nil
                presentingThread = nil
                searching = false
                route = nil
                browseDrafts = false
                history = nil
                replyAnchor = nil
                sourceFilter = nil
                reportTarget = nil
                rooms.clear()
                guard section == .messages else {
                    store.suspend()
                    store = MessagesStore()
                    return
                }
                store.synchronize(with: auth)
                activateInbox()
            }
            .onCampusBlock(auth) { change in
                guard section == .messages else { return }
                if change.blocked {
                    if selected?.peer.uid == change.uid {
                        pendingOpen = nil
                        initialSource = nil
                        messageDraft = nil
                    }
                    store.removeUnavailablePeer(change.uid)
                }
                guard scenePhase == .active, selected == nil, activeRoom == nil else { return }
                Task { await bootstrap() }
            }
            .onChange(of:selected?.id) { prior, current in
                guard prior != nil, prior != current else { return }
                presentingThread = nil
                history = nil
                replyAnchor = nil
                reportTarget = nil
                route = nil
            }
            .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { note in
                guard section == .messages, let event = note.object as? FileWithdrawal else { return }
                store.recordWithdrawal(conversation:event.conversation,message:event.message)
            }
            .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in
                if section == .messages, scenePhase == .active { Task { await store.refreshAttachments() } }
            }
            .onReceive(NotificationCenter.default.publisher(for:.campusReceiptsChanged)) { _ in
                guard section == .messages, scenePhase == .active else { return }
                Task {
                    if selected != nil { await store.refreshReceipts() }
                    else { await store.refreshConversationList() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:.campusDirectChanged)) { _ in
                guard section == .messages, scenePhase == .active else { return }
                Task {
                    if let selected { await store.loadMessages(selected.id) }
                    else { await store.refreshConversationList() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
                if section == .messages, scenePhase == .active, selected == nil { Task { await reloadRooms() } }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { restartInbox() }
                else if phase == .background {
                    stopInbox()
                    origin = nil
                    lookupSelection = nil
                    presentingThread = nil
                    history = nil; replyAnchor = nil; sourceFilter = nil; searching = false
                    route = nil; reportTarget = nil; browseDrafts = false
                    rooms.clear(); store.suspend()
                } else { store.flushDraft() }
            }
            .overlay {
                if scenePhase == .background {
                    Color(uiColor:.systemBackground).ignoresSafeArea().overlay { Image(systemName:"lock.fill").foregroundStyle(.secondary) }
                }
            }
            .onDisappear {
                stopInbox()
                store.flushDraft()
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if store.hasVerifiedIdentity, let warning = store.draftIssue {
                    Text(warning).font(.footnote).foregroundStyle(UniColor.secondary).padding(10)
                }
                if store.hasVerifiedIdentity, let error = selected == nil ? store.conversationError : store.syncError {
                    HStack {
                        Text(error).uniFont(12).foregroundStyle(UniColor.secondary)
                        Spacer()
                        Button("重试") {
                            Task {
                                if selected == nil { await bootstrap() }
                                else { await store.synchronizeMessages() }
                            }
                        }
                            .uniFont(12, weight: .semibold).foregroundStyle(UniColor.blue)
                    }
                    .padding(14).background(UniColor.paper)
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { !embedded && auth.loginRequested },
                set: { auth.loginRequested = $0 }
            )) {
                LoginView()
                    .environment(auth)
            }
    }

    private var destination: Binding<ConversationOrigin?> {
        Binding(get:{
            guard section == .messages else { return nil }
            if let activeRoom { return .group(activeRoom) }
            guard store.hasVerifiedIdentity, let selected else { return nil }
            return .direct(selected.id)
        },set:{ target in
            guard target == nil, scenePhase != .background else { return }
            if activeRoom != nil { activeRoom = nil }
            else if let current = selected?.id {
                if pendingOpen == current { overrideRequestedConversation() }
                store.select(nil)
            }
        })
    }

    private func finishLookup() {
        defer { lookupSelection = nil }
        guard scenePhase == .active, selected == nil, activeRoom == nil else { return }
        if let lookupSelection, lookupSelection.viewer == TeamViewer(auth) {
            origin = nil
            initialOwner = lookupSelection.viewer
            pendingOpen = lookupSelection.id
            initialSource = nil
            messageDraft = nil
        }
        Task { await bootstrap() }
    }

    private func directThread(_ selected: ConversationView) -> some View {
        thread(selected)
            .environment(covers)
            .navigationTitle(selected.peer.nickname)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible,for:.navigationBar)
            .toolbar {
                UniTopGroup(placement:.topBarTrailing) {
                    let saved = store.drafts.filter { $0.value.belongs(to:selected) }
                    if !saved.isEmpty {
                        UniMenu {
                            ForEach(saved) { row in
                                UniMenuOption { store.openDraft(source:nil,id:row.id) } label: {
                                    Text(row.value.isReply ? "引用回复" : row.value.visibleSource?.title ?? "私信草稿")
                                    Text(String(row.value.text.prefix(30)))
                                }
                            }
                        } label: { Label("本会话草稿",systemImage:"doc.text") }
                    }
                    Button("查找聊天记录",systemImage:"magnifyingglass") { history = selected }
                        .accessibilityIdentifier("direct.search.open")
                    UserProfileLink(uid:selected.peer.uid,name:selected.peer.nickname,chat:.direct(selected.id)) {
                        UniAvatar(url:selected.peer.avatarUrl,name:selected.peer.nickname,size:29,shape:.circle)
                    }
                    .accessibilityHint("UID \(selected.peer.uid)")
                    if !embedded { UniBarButton(.close) { dismiss() } }
                }
            }
            .onAppear { presentingThread = selected.id }
            .onDisappear { if presentingThread == selected.id { presentingThread = nil }; store.flushDraft() }
    }

    private var signedOut: some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left.and.bubble.right")
                .uniFont(34)
                .foregroundStyle(UniColor.tertiary)
            Text(auth.isSessionRecoveryPending ? "正在确认登录状态" : "登录后查看私信")
                .uniFont(18, weight: .bold)
                .foregroundStyle(.primary)
            if auth.isRestoring {
                UniBusy().tint(UniColor.blue)
            } else if auth.isSessionRecoveryPending {
                Text(auth.recoveryError ?? "请稍后重试")
                    .uniFont(12).foregroundStyle(UniColor.secondary)
                Button("重试") { Task { await auth.restore() } }
                    .buttonStyle(UniPrimaryButtonStyle()).padding(.horizontal, 40)
            } else {
                Button("去登录") { auth.requireLogin() }
                    .buttonStyle(UniPrimaryButtonStyle()).padding(.horizontal, 40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Keep the source filter within reach without pinning a permanent label
    /// to a classmate or spending another full row on two secondary actions.
    private var conversationFilters: some View {
        let viewer = TeamViewer(auth)
        return HStack(spacing:1) {
            Button { searching = true } label: {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").font(.system(size:15,weight:.medium))
                    ViewThatFits(in:.horizontal) {
                        Text("搜索消息、同学或群聊").fixedSize()
                        Text("搜索消息").fixedSize()
                        Text("搜索").lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength:0)
                }
                .padding(.horizontal,13)
                .frame(minHeight:40)
                .uniFont(15).foregroundStyle(UniColor.tertiary)
                .background(UniColor.paper,in:RoundedRectangle(cornerRadius:13,style:.continuous))
                .frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale:0.98))
            .accessibilityLabel("搜索消息、同学或群聊")
            .accessibilityIdentifier("inbox.search.open")
            .padding(.trailing,5)
            Button {
                guard viewer == TeamViewer(auth), auth.isAuthenticated, !auth.isSessionRecoveryPending else { return }
                withAnimation(still ? nil : UniMotion.change) {
                    unreadViewer.wrappedValue = onlyUnread ? nil : viewer
                }
            } label: {
                Image(systemName:onlyUnread ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    .font(.system(size:20,weight:.medium))
                    .frame(width:44,height:44).contentShape(Rectangle())
                    .foregroundStyle(onlyUnread ? UniColor.link : UniColor.secondary)
            }
            .accessibilityLabel(onlyUnread ? "查看全部会话" : "只看未读")
            .accessibilityValue(onlyUnread ? "已筛选未读" : "全部会话")
            .buttonStyle(TactileButton())
            UniMenu {
                ForEach(ConversationKind.allCases) { kind in
                    UniMenuOption(kind.name,systemImage:kind.icon) { sourceFilter = kind }
                }
            } label: {
                Image(systemName:"tray.full").font(.system(size:19,weight:.medium))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }
            .accessibilityLabel("私信来源").foregroundStyle(UniColor.secondary)
        }
    }

    private var list: some View {
        let entries = InboxEntry.merge(direct:conversations,rooms:rooms.rows,unreadOnly:onlyUnread)
        return List {
            conversationFilters
                .listRowInsets(EdgeInsets(top:5,leading:16,bottom:6,trailing:12))
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            if let problem = rooms.error {
                Button(problem + " · 重试群聊") { Task { await reloadRooms() } }.font(.footnote)
            }
            if !store.drafts.isEmpty {
                Button { browseDrafts = true } label: {
                    Label("未发出的私信  \(store.drafts.count)",systemImage:"doc.text")
                }
            }
            if entries.isEmpty && (isLoading || rooms.loading) {
                UniLoadingState("加载会话…").listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else if entries.isEmpty && store.conversationError == nil && rooms.error == nil {
                UniEmptyState(icon:"bubble.left.and.bubble.right", title:onlyUnread ? "暂时没有未读会话" : "还没有会话",
                              message:onlyUnread ? "点上方筛选查看全部" : "从校园群、PO、商品、圈内话题或文件开始聊天")
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            } else {
                ForEach(entries) { entry in
                    switch entry {
                    case .room(let group):
                        Button {
                            guard activeRoom == nil, selected == nil else { return }
                            overrideRequestedConversation()
                            store.select(nil)
                            origin = .group(group.id)
                            activeRoom = group.id
                        } label: {
                            RoomCell(room:group)
                        }.buttonStyle(TactileButton(scale:0.98)).listRowBackground(Color.clear)
                            .accessibilityIdentifier("inbox.room.\(group.id)")
                            .listRowInsets(EdgeInsets(top:7,leading:17,bottom:7,trailing:18))
                            .listRowSeparator(.hidden)
                            .conversationSource(.group(group.id), in:rows, still:still)
                    case .direct(let conversation):
                        directRow(conversation)
                    }
                }
            }
            if rooms.cursor != nil {
                Button("加载更多群聊") { Task { await reloadRooms(more:true) } }
                    .font(.subheadline).disabled(rooms.loading)
            }
            if store.hasMoreConversations {
                VStack(spacing: 8) {
                    if let error = store.conversationPageError {
                        Text(error).uniFont(12).foregroundStyle(UniColor.secondary)
                    }
                    if store.isLoadingMoreConversations { UniBusy() }
                    else {
                        Button(store.conversationPageError == nil ? "加载更多会话" : "重新加载") {
                            Task { await store.loadMoreConversations() }
                        }
                        .uniFont(13, weight: .semibold).foregroundStyle(UniColor.blue)
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(embedded ? .hidden : .automatic)
        .background(embedded ? UniColor.surface : Color.clear)
        .refreshable { await store.refreshConversationList(); await reloadRooms() }
    }

    private func directRow(_ conversation: ConversationView) -> some View {
        HStack(alignment:.top, spacing: 12) {
            UserProfileLink(uid: conversation.peer.uid, name: conversation.peer.nickname) {
                UniAvatar(url: conversation.peer.avatarUrl, name: conversation.peer.nickname, size: 50, shape: .circle)
            }.padding(.vertical,4)
            Button {
                guard activeRoom == nil, selected == nil else { return }
                overrideRequestedConversation()
                origin = .direct(conversation.id)
                store.select(conversation)
                Task { await store.loadMessages(conversation.id) }
            } label: {
                let unsent = store.drafts.first { $0.value.belongs(to: conversation) }
                let shared = unsent == nil ? CampusCard(message:conversation.lastMessage ?? "",space:CardEnvironment.space) : nil
                let title = shared.map { $0.label + " · " + $0.title } ?? conversation.lastMessage ?? "开始聊天"
                ConversationSummary(name:conversation.peer.nickname, stamp:RelativeTime.text(from:conversation.lastMessageAt),
                                    preview:unsent?.value.text ?? title,
                                    unread:conversation.unreadCount ?? 0, notice:unsent == nil ? "" : "草稿")
                    .padding(.vertical,4).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale:0.98))
            .accessibilityIdentifier("inbox.direct.\(conversation.id)")
        }
        .listRowInsets(EdgeInsets(top:7,leading:17,bottom:7,trailing:18))
        .listRowSeparator(.hidden)
        .conversationSource(.direct(conversation.id), in:rows, still:still)
        .listRowBackground(Color.clear)
    }

    private func thread(_ conversation: ConversationView) -> some View {
        VStack(spacing: 0) {
            let foreground = paneVisible && scenePhase == .active && presentingThread == conversation.id && selected?.id == conversation.id && reportTarget == nil && route == nil
                && sourceFilter == nil && !browseDrafts && history == nil && !searching && !covers.obscured
            DirectTranscript(store: store, conversation: conversation.id, owner: auth.profile?.id, active: foreground,
                             target: $replyAnchor) { proxy in
                if store.isLoadingMessages {
                    UniLoadingState("加载消息…")
                } else if let error = store.messageError {
                    Text(error).uniFont(12).foregroundStyle(UniColor.secondary)
                    Button("重新加载消息") { Task { await store.loadMessages(conversation.id) } }
                        .uniFont(13, weight: .semibold).foregroundStyle(UniColor.blue)
                }
                if store.hasOlderMessages {
                    if let error = store.historyError {
                        Text(error).uniFont(12).foregroundStyle(UniColor.secondary)
                    }
                    if store.isLoadingHistory { UniBusy().padding(10) }
                    else {
                        Button(store.historyError == nil ? "查看更早消息" : "重新加载历史") {
                            let anchor = messages.first?.id
                            Task {
                                await store.loadOlderMessages()
                                guard selected?.id == conversation.id else { return }
                                if let anchor { proxy.scrollTo(anchor, anchor: .top) }
                            }
                        }
                        .uniFont(12, weight: .semibold).foregroundStyle(UniColor.blue)
                        .padding(.vertical, 10)
                    }
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    // U05：和上一条隔 5 分钟以上才显示一次时间。
                    if MessageTimeline.showsTime(previous: index > 0 ? messages[index - 1].createdAt : nil,
                                                 current: message.createdAt) {
                        Text(MessageTimeline.label(message.createdAt))
                            .uniFont(11, weight: .medium)
                            .foregroundStyle(UniColor.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, index > 0 ? 6 : 0)
                    }
                    bubble(message, conversation: conversation)
                        .quotedHighlight(replyAnchor?.id == message.id)
                        .directFrame(message.id, in: conversation.id)
                        .id(message.id)
                }
                ForEach(store.pendingMessages) { pending in
                    pendingBubble(pending).id(pending.id)
                }
            }.id(conversation.id)
            .background(UniColor.paper)
            DirectEntry(store: store, route: $route) { id in
                replyAnchor = ReplyAnchor(id:id,conversation:conversation.id)
            }.id(conversation.id)
        }
    }

    private func bubble(_ message: MessageView, conversation: ConversationView) -> some View {
        let mine = message.senderId == auth.profile?.id
        return HStack(alignment: .top, spacing: 8) {
            if mine {
                CopyMargin(minimum: messageSize.isAccessibilitySize ? 8 : 40, mine: true,
                           item: message.id, receipt: $copied)
            } else {
                // 对方的每条消息左侧带头像，点头像进对方主页。
                UserProfileLink(uid: conversation.peer.uid, name: conversation.peer.nickname, chat: .direct(conversation.id)) {
                    UniAvatar(url: conversation.peer.avatarUrl, name: conversation.peer.nickname, size: 34, shape: .circle)
                }
                .accessibilityIdentifier("direct.peer.\(message.id)")
                .accessibilityLabel("\(conversation.peer.nickname)的主页")
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if let source = message.inlineInquiry {
                    SourceButton(source: source, route: $route)
                        .accessibilityIdentifier("direct.inquiry.\(message.id)")
                }
                if let id = message.replyToId {
                    ChatReplyLine(peer:conversation.peer.nickname,original:store.parent(id)) {
                        replyAnchor = ReplyAnchor(id:id,conversation:conversation.id)
                    }
                    .accessibilityIdentifier("direct.reply.\(message.id)")
                }
                VStack(alignment:mine ? .trailing : .leading,spacing:5) {
                    if message.attachment != nil { DirectFileCard(message:message) }
                    if !message.content.isEmpty {
                        if message.attachment == nil, let card = CampusCard(message:message.content,space:CardEnvironment.space) {
                            CampusMessageCard(card:card,route:$route)
                        } else {
                            Text(verbatim:message.content)
                            .accessibilityIdentifier("direct.text.\(message.id)")
                                .uniFont(16).lineSpacing(2)
                                .foregroundStyle(mine ? UniColor.sentInk : UniColor.ink)
                                .padding(.horizontal,14).padding(.vertical,10)
                                .background(mine ? UniColor.sentBubble : UniColor.surface,
                                            in:UnevenRoundedRectangle(topLeadingRadius:mine ? 18 : 6,
                                                                      bottomLeadingRadius:18,
                                                                      bottomTrailingRadius:18,
                                                                      topTrailingRadius:mine ? 6 : 18,
                                                                      style:.continuous))
                        }
                    }
                }
                .uniContextMenu(enabled: !mine || !message.content.isEmpty || (message.acceptsReply && !store.isSending)) {
                    if message.acceptsReply && !store.isSending {
                        Button("引用回复",systemImage:"arrowshape.turn.up.left") { store.quote(message) }
                    }
                    if !message.content.isEmpty {
                        Button("复制",systemImage:"doc.on.doc") {
                            copied = SocialCopy.write(message.content, item: message.id)
                        }
                    }
                    if !mine {
                        Button("举报对方",systemImage:"exclamationmark.bubble") {
                            reportTarget = .user(uid:conversation.peer.uid,name:conversation.peer.nickname)
                        }
                    }
                }
                if mine && message.id == messages.last?.id {
                    Text(message.read == true ? "已读" : "已发送").uniFont(10, weight: .semibold).foregroundStyle(UniColor.tertiary)
                }
            }
            if !mine {
                CopyMargin(minimum: messageSize.isAccessibilitySize ? 8 : 40, mine: false,
                           item: message.id, receipt: $copied)
            } else {
                ownAvatar
            }
        }
        .modifier(ChatReplyGesture(enabled:message.acceptsReply && !store.isSending) { store.quote(message) })
    }

    private var ownAvatar: some View {
        UniAvatar(url: auth.profile?.avatarUrl, name: auth.profile?.nickname ?? "我", size: 34, shape: .circle)
            .accessibilityHidden(true)
    }

    private func pendingBubble(_ pending: PendingMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Spacer(minLength: messageSize.isAccessibilitySize ? 8 : 40)
            VStack(alignment: .trailing, spacing: 7) {
                if let id = pending.replyToId {
                    ChatReplyLine(peer:selected?.peer.nickname ?? "同学",original:store.parent(id)) {
                        replyAnchor = ReplyAnchor(id:id,conversation:pending.conversationID)
                    }
                } else if let source = pending.source { SourceButton(source: source, route: $route) }
                VStack(alignment:.trailing,spacing:5) {
                    if let item = pending.file {
                        let photo = item.type == "image/jpeg"
                        Label(photo ? "照片" : item.name,systemImage:photo ? "photo" : "doc.fill").lineLimit(2)
                    }
                    if !pending.content.isEmpty { Text(verbatim:pending.content) }
                }
                    .uniFont(14).foregroundStyle(.primary)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(UniColor.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: UniRadius.tile))
                    .overlay(RoundedRectangle(cornerRadius: UniRadius.tile).stroke(UniColor.blue.opacity(0.24), lineWidth: 1))
                if pending.isSending {
                    HStack(spacing: 6) {
                        UniBusy().controlSize(.mini)
                        Text(pending.needsPriceReview ? "正在核对标价" : "正在发送").uniFont(11, weight: .semibold)
                    }.foregroundStyle(UniColor.secondary)
                } else {
                    Text(pending.errorMessage ?? "未确认发送，请重试")
                        .uniFont(11).foregroundStyle(UniColor.secondary)
                    HStack(spacing: 18) {
                        Button("不再重试") { store.discardRetry(pending.id) }
                            .foregroundStyle(UniColor.secondary)
                        Button(pending.needsPriceReview ? "核对标价" : "重试") { Task { await store.retryMessage(pending.id) } }
                            .foregroundStyle(UniColor.blue).disabled(isSending || store.priceReview != nil)
                    }
                    .uniFont(12, weight: .semibold).frame(minHeight: 44)
                }
            }
            ownAvatar
        }
    }

    private func overrideRequestedConversation() {
        pendingOpen = nil
        initialSource = nil
        messageDraft = nil
        lookupSelection = nil
    }

    private func stopInbox() {
        startup?.cancel()
        startup = nil
    }

    private func leaveConversations() {
        stopInbox()
        overrideRequestedConversation()
        initialOwner = nil
        origin = nil
        activeRoom = nil
        presentingThread = nil
        // Revoke in-flight list and room reads, even if the same person
        // immediately switches back. The filter lives in InboxView.
        store.suspend()
        store = MessagesStore()
        rooms.clear()
    }

    private func restartInbox() {
        stopInbox()
        activateInbox()
    }

    private func activateInbox() {
        guard section == .messages, scenePhase == .active else { return }
        // Rebind synchronously on each return, before any cancellable read.
        store.synchronize(with: auth)
        guard auth.isAuthenticated, !auth.isSessionRecoveryPending, store.hasVerifiedIdentity else {
            if !auth.isSessionRecoveryPending { overrideRequestedConversation() }
            return
        }
        guard startup == nil else { return }
        let viewer = TeamViewer(auth)
        startup = Task { @MainActor in
            guard !Task.isCancelled, viewer == TeamViewer(auth) else { return }
            await bootstrap()
        }
    }

    private func bootstrap() async {
        guard section == .messages, scenePhase == .active, !Task.isCancelled,
              !auth.isSessionRecoveryPending, store.hasVerifiedIdentity else { return }
        let viewer = TeamViewer(auth)
        guard viewer.user != nil else {
            if !auth.isSessionRecoveryPending { overrideRequestedConversation() }
            return
        }
        if let initialOwner, initialOwner != viewer { overrideRequestedConversation() }
        initialOwner = viewer
        let requested = pendingOpen
        store.refreshDrafts()
        await store.loadConversations(initialConversationID: requested)
        guard section == .messages, scenePhase == .active, TeamViewer(auth) == viewer,
              store.hasVerifiedIdentity, !Task.isCancelled else { return }
        if let requested, pendingOpen == requested, selected?.id == requested {
            if initialSource != nil || messageDraft != nil { store.openDraft(source:initialSource,id:messageDraft) }
            messageDraft = nil
            initialSource = nil
            pendingOpen = nil
        }
        #if DEBUG
        if selected == nil, activeRoom == nil,
           ProcessInfo.processInfo.arguments.contains("-open-thread"),
           let first = conversations.first {
            store.select(first)
        }
        #endif
        if let selected {
            await store.loadMessages(selected.id)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-send-test"), !Task.isCancelled, scenePhase == .active,
               TeamViewer(auth) == viewer, store.selected?.id == selected.id,
               store.draftSource == nil, store.draft.isEmpty, store.draftFile == nil, store.replyToId == nil,
               store.pendingMessages.isEmpty, store.priceReview == nil {
                store.draft = "iOS 自动测试消息"
                await store.send()
            }
            #endif
        }
        guard section == .messages, scenePhase == .active, TeamViewer(auth) == viewer,
              store.hasVerifiedIdentity, !Task.isCancelled else { return }
        if selected == nil { await reloadRooms() }
    }

    private func reloadRooms(more: Bool = false) async {
        guard section == .messages, scenePhase == .active, auth.isAuthenticated,
              store.hasVerifiedIdentity, auth.profile?.schoolId != nil, selected == nil else {
            rooms.clear()
            return
        }
        await rooms.reload(more:more) { token in
            do { return try await APIClient.shared.campusGroups(cursor:token) }
            catch {
                if GroupTimeline.denied(error) { rooms.clear() }
                throw error
            }
        }
    }

}
