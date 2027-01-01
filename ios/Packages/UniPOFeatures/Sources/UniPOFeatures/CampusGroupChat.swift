import SwiftUI
import UniPOCore
import UniPOUI

enum RoomIntent {
    case mention(RoomPerson), direct(RoomPerson), reply(RoomLine), react(RoomLine,String)
    case view(Int64), context(Int64), attachment(RoomLine), report(RoomLine), remove(RoomLine), pin(RoomLine)
    case card(CampusDestination), poll(Int64)
}

private enum RoomModal: Identifiable, Hashable {
    case report(Int64), line(Int64), file(Int64), poll(Int64), createPoll
    case destination(CampusDestination)
    var id: Self { self }
}

struct CampusGroupChat: View {
    let id: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.campusContentVisible) private var paneVisible
    @State private var timeline: GroupTimeline
    @State private var covers = ChatCovers()
    @State private var draft: RoomWriting
    @State private var sheet: RoomModal?
    @State private var dialog: ConversationView?
    @State private var destructive: RoomLine?
    @State private var busy = false
    @State private var error: String?
    @State private var active = false
    @State private var details = false
    @State private var finding = false
    @State private var announcement = false
    @State private var goToTail = 0
    @State private var jump: ReplyAnchor?
    @State private var sendReceipt = 0
    @State private var success: String?

    init(id: Int64) {
        self.id = id
        _timeline = State(initialValue:GroupTimeline(id:id))
        _draft = State(initialValue:RoomWriting(id:id))
    }

    private var front: Bool {
        paneVisible && phase == .active && active && sheet == nil && dialog == nil && destructive == nil && !details && !announcement && !finding && error == nil && !covers.obscured
    }
    private var viewer: TeamViewer { TeamViewer(auth) }

    var body: some View {
        presentedChat
            .uniConfirmationDialog(removalTitle, isPresented: removalPresented,
                                titleVisibility: .visible, presenting: destructive) { line in
                Button(line.mine ? "撤回" : "移除", role: .destructive) {
                    perform { try await APIClient.shared.groupErase(line) }
                }
            } message: { _ in Text("群内将不再显示原文、引用内容和附件。") }
            .overlay {
                if phase == .background {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                        .overlay { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                }
            }
    }

    private var removalTitle: String {
        destructive?.mine == true ? "撤回这条消息？" : "移除这条消息？"
    }

    private var removalPresented: Binding<Bool> {
        Binding(get: { destructive != nil }, set: { if !$0 { destructive = nil } })
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private var presentedChat: some View {
        observedTimeline
            .fullScreenCover(item: $dialog) { direct in MessagesView(initialConversation: direct).environment(auth) }
            .fullScreenCover(item: $sheet) { target in modal(target).environment(auth) }
            .uniAlert("群聊", isPresented: errorPresented) {
                Button("好", role: .cancel) {}
            } message: { Text(error ?? "") }
    }

    private var observedTimeline: some View {
        activeChat
            .onReceive(NotificationCenter.default.publisher(for: .campusRoomsChanged)) { _ in
                if phase == .active { reloadTimeline() }
            }
            .onChange(of: timeline.seatEpoch) { _, _ in
                // Rejoining creates a new membership even when the room has the same ID.
                clearSheets()
                synchronizeDraft()
            }
            .onChange(of: timeline.rows) { _, rows in updateQuote(rows) }
            .onChange(of: timeline.detail?.joined) { _, joined in membershipChanged(joined) }
    }

    private var activeChat: some View {
        navigableChat
            .onAppear { active = true }
            .onDisappear { active = false; draft.flush() }
            .task(id: auth.authenticationRevision) {
                if phase == .active { await loadForCurrentAccount() }
            }
            .onChange(of: viewer) { _, _ in
                draft.close(purge: false)
                timeline.reset()
                clearSheets()
                dismiss()
            }
            .onChange(of: phase) { _, next in handlePhase(next) }
    }

    private var navigableChat: some View {
        titledChat
            .uniNavigationDestination(isPresented: $details) {
                CampusRoomInfo(timeline: timeline, reply: quoteFromHistory) { details = false; dismiss() }
            }
            .uniNavigationDestination(isPresented: $finding) {
                RoomFinder(timeline: timeline, initial: .all, reply: quoteFromHistory)
            }
            .uniNavigationDestination(isPresented: $announcement) { RoomAnnouncement(timeline: timeline) }
    }

    private var chatContent: some View {
        Group {
            if let value = timeline.detail {
                if value.joined {
                    conversation(value).environment(covers).id(timeline.seatEpoch)
                } else {
                    RoomEntrance(room:value.room) { action, reason in
                        requestMembership(value.room, action: action, reason: reason)
                    }.disabled(busy)
                }
            } else if let issue = timeline.issue {
                UniErrorState(issue) { reloadTimeline() }
            } else {
                UniLoadingState("打开群聊…")
            }
        }
    }

    private var titledChat: some View {
        chatContent
            .navigationTitle(timeline.detail?.room.title ?? "校园群")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let info = timeline.detail, info.joined {
                    UniTopItem(placement: .principal) {
                        Button { details = true } label: {
                            HStack(spacing:8) {
                                if !typeSize.isAccessibilitySize {
                                    RoomIcon(theme:info.room.theme,size:34,avatarURL:info.room.avatarUrl)
                                }
                                VStack(alignment:.leading,spacing:1) {
                                    Text(info.room.title).font(.subheadline.weight(.semibold))
                                        .lineLimit(1).foregroundStyle(UniColor.ink)
                                    if !typeSize.isAccessibilitySize {
                                        Text("\(info.room.memberCount) 人").font(.caption2)
                                            .monospacedDigit().foregroundStyle(UniColor.tertiary)
                                    }
                                }
                            }.frame(maxWidth:210,alignment:.leading).contentShape(Rectangle())
                        }
                        .buttonStyle(TactileButton(scale:0.985))
                        .accessibilityLabel(info.room.title + "，\(info.room.memberCount) 人")
                        .accessibilityHint("查看群资料")
                    }
                    UniTopGroup(placement: .primaryAction) {
                        Button("搜索群消息", systemImage: "magnifyingglass") { finding = true }
                            .accessibilityIdentifier("group.search.open")
                        Button { details = true } label: { UniBarGlyph(.more) }
                            .accessibilityLabel("群资料")
                            .accessibilityIdentifier("group.info.open")
                    }
                }
            }
    }

    private func requestMembership(_ room: CampusRoom, action: String, reason: String) {
        perform {
            try await APIClient.shared.groupMembership(room, action: action, reason: reason)
            if action == "DECLINE" || action == "CANCEL" { dismiss() }
        }
    }

    private func reloadTimeline() {
        Task { await timeline.load() }
    }

    private func loadForCurrentAccount() async {
        if auth.isAuthenticated { await timeline.load(as: auth.profile?.id) }
    }

    private func handlePhase(_ next: ScenePhase) {
        if next == .active {
            Task { await loadForCurrentAccount() }
            return
        }
        draft.flush()
        if next == .background {
            draft.close(purge: false)
            timeline.suspend()
            clearSheets()
        }
    }

    private func membershipChanged(_ joined: Bool?) {
        switch joined {
        case .some(true):
            synchronizeDraft()
        case .some(false):
            clearSheets()
            draft.close(purge: true)
        case .none:
            draft.flush()
            draft.close(purge: false)
        }
    }

    private func synchronizeDraft() {
        guard let info = timeline.detail, info.joined, let profile = auth.profile, let school = profile.schoolId else { return }
        draft.open(info,space:.init(owner:profile.id,school:school))
    }

    private func clearSheets() {
        jump = nil
        sheet = nil
        dialog = nil
        destructive = nil
        details = false
        announcement = false
        finding = false
        success = nil
        error = nil
    }

    @ViewBuilder private func modal(_ target: RoomModal) -> some View {
        switch target {
        case .destination(let destination):
            destination.destination
        case .poll(let message):
            SchoolSheet { RoomPollReader(group:id,message:message) }
        case .createPoll:
            if let info = timeline.detail, info.joined {
                RoomPollEditor(room: info.room, onSent: pollSent)
            } else { CampusPageUnavailable("暂时无法在这个群里发起投票") }
        case .file(let message):
            SchoolSheet { RoomFileViewer(group:id,message:message) }
        case .line(let message):
            SchoolSheet { RoomWindowView(group:id,message:message,reply:timeline.detail?.canSend == true ? quoteFromHistory : nil) }
        case .report(let message):
            SchoolSheet {
                RoomFeedback(group:id,message:message) {
                    sheet = nil
                    banner("已提交给群管理组")
                }
            }
        }
    }

    private func pollSent() {
        sheet = nil
        Task {
            await timeline.load()
            goToTail += 1
            campusRoomChanged()
        }
    }

    private func conversation(_ info: RoomDetail) -> some View {
        VStack(spacing:0) {
            if let message = timeline.issue {
                Button(action: reloadTimeline) {
                    Label(message + " · 重试",systemImage:"arrow.clockwise").font(.footnote).padding(10)
                }
            }
            if let notice = info.notice, !notice.acknowledged {
                strip("megaphone",title:"公告",text:notice.content,action:"待确认") { announcement = true }
            } else if info.transferOffered {
                strip("person.badge.key",title:"交接",text:"群主邀请你接管群聊",action:"查看") { details = true }
            } else if let pin = info.pinned {
                strip("pin",title:"置顶",text:pin.preview,action:"查看") { handle(.view(pin.id)) }
            }
            if let success { Text(success).font(.footnote).padding(7).foregroundStyle(UniColor.link) }
            RoomTranscript(timeline:timeline,foreground:front,goToTail:goToTail,target:$jump,handle:handle)
            if info.canSend {
                RoomComposer(draft:draft,receipt:sendReceipt,open:{ handle(.view($0)) },createPoll:{ sheet = .createPoll },send:send)
                    .disabled(busy)
            } else {
                Text(info.muteAll ? "全员禁言中" : "当前暂时无法发言")
                    .font(.subheadline).foregroundStyle(.secondary).padding(16)
            }
        }
        .background(UniColor.paper)
        .animation(reduced ? nil : UniMotion.feedback,value:info.notice?.acknowledged)
    }

    private func strip(_ icon:String, title:String, text:String, action:String, tap:@escaping () -> Void) -> some View {
        Button(action:tap) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) :
                AnyLayout(HStackLayout(spacing:9))
            layout {
                HStack(spacing:5) {
                    Image(systemName:icon).accessibilityHidden(true)
                    Text(title).fontWeight(.semibold)
                }.fixedSize().foregroundStyle(UniColor.link)
                Text(text).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .multilineTextAlignment(.leading).foregroundStyle(UniColor.secondary)
                    .frame(maxWidth:.infinity,alignment:.leading)
                Text(action).font(.caption.weight(.medium)).foregroundStyle(UniColor.link).fixedSize()
            }
            .font(.footnote).padding(.horizontal,15).padding(.vertical,typeSize.isAccessibilitySize ? 9 : 0)
            .frame(minHeight:44).contentShape(Rectangle())
            .background(UniColor.surface)
            .overlay(alignment:.bottom) { Rectangle().fill(UniColor.ink.opacity(0.06)).frame(height:0.5) }
        }.buttonStyle(TactileButton(scale:0.994))
    }

    private func quoteFromHistory(_ line: RoomLine) {
        guard !busy, timeline.detail?.canSend == true, line.groupId == id, !line.withdrawn else { return }
        sheet = nil; details = false; finding = false
        draft.reply(to:line)
        goToTail += 1
    }

    // A search result can predate the window shown in the conversation.
    private func updateQuote(_ rows: [RoomLine]) {
        guard phase == .active, timeline.detail?.joined == true, let saved = draft.quote, !draft.sending else { return }
        if rows.contains(where:{ $0.id == saved.id }) { draft.refreshQuote(rows); return }
        let key = draft.key, owner = viewer, seat = timeline.seatEpoch
        Task {
            do {
                let item = try await APIClient.shared.roomLine(id,message:saved.id)
                guard draft.key == key, owner == viewer, seat == timeline.seatEpoch,
                      draft.quote?.id == saved.id, timeline.detail?.joined == true else { return }
                draft.refreshQuote([item])
            } catch {
                if GroupTimeline.denied(error), draft.key == key, owner == viewer, seat == timeline.seatEpoch {
                    draft.refreshQuote([])
                }
            }
        }
    }

    private func handle(_ action: RoomIntent) {
        guard let info = timeline.detail, info.joined, !busy else { return }
        switch action {
        case .reply(let line): draft.reply(to:line)
        case .mention(let person):
            guard front, info.canSend, !draft.sending, person.id != info.me?.id,
                  RoomMentionText(person) != nil, timeline.rows.contains(where: {
                      !$0.mine && !$0.withdrawn && $0.groupId == id && $0.author == person
                  }) else { return }
            draft.notify(person)
        case .view(let message):
            guard front, message > 0 else { return }
            jump = ReplyAnchor(id: message, conversation: id)
        case .context(let message): sheet = .line(message)
        case .poll(let message): sheet = .poll(message)
        case .attachment(let line): sheet = .file(line.id)
        case .card(let target): sheet = .destination(target)
        case .report(let line): sheet = .report(line.id)
        case .remove(let line): destructive = line
        case .react(let line,let emoji):
            perform { _ = try await APIClient.shared.groupReact(line,emoji:emoji) }
        case .pin(let line):
            let pinnedID: Int64? = info.pinned?.id == line.id ? nil : line.id
            perform { _ = try await APIClient.shared.groupPin(info.room, messageID: pinnedID) }
        case .direct(let person):
            let owner = viewer, seat = timeline.seatEpoch
            perform(refresh:false) {
                let direct = try await APIClient.shared.createConversation(peerUid:person.uid,source:.group(id))
                guard owner == viewer, seat == timeline.seatEpoch, active, timeline.detail?.joined == true,
                      direct.peer.uid == person.uid else { return }
                dialog = direct
            }
        }
    }

    private func banner(_ value: String) {
        success = value
        Task {
            try? await Task.sleep(for:.seconds(3))
            if success == value { success = nil }
        }
    }

    private func send() {
        guard front, !busy, draft.valid, timeline.detail?.canSend == true, auth.isAuthenticated else { return }
        let owner = viewer, seat = timeline.seatEpoch, key = draft.key
        Task {
            guard key == draft.key, front else { return }
            await sendDraft(owner: owner, seat: seat)
        }
    }

    private func sendDraft(owner: TeamViewer, seat: UUID) async {
        guard owner == viewer, seat == timeline.seatEpoch, timeline.detail?.canSend == true else { return }
        do {
            let deliver: RoomWriting.Deliver = { room, text, key, mention, reply, file in
                try await APIClient.shared.groupSend(room, text: text, clientKey: key,
                    mention: mention, reply: reply, file: file, expectedRevision: owner.revision)
            }
            let sent = try await draft.send(to: deliver)
            guard sent, owner == viewer, seat == timeline.seatEpoch else { return }
            if active, phase == .active { sendReceipt &+= 1 }
            await timeline.load()
            guard owner == viewer, seat == timeline.seatEpoch else { return }
            goToTail += 1
            campusRoomChanged()
        } catch {
            if owner == viewer, seat == timeline.seatEpoch, timeline.detail?.joined == true {
                self.error = error.localizedDescription + "。消息内容已保留，可重试。"
                await timeline.load()
            }
        }
    }

    private func perform(refresh: Bool = true, _ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, auth.isAuthenticated else { return }
        let owner = viewer, seat = timeline.seatEpoch
        busy = true
        Task { @MainActor in
            defer { busy = false }
            guard owner == viewer, seat == timeline.seatEpoch else { return }
            do {
                try await operation()
                if refresh && owner == viewer && seat == timeline.seatEpoch { campusRoomChanged() }
            } catch {
                if owner == viewer && seat == timeline.seatEpoch {
                    self.error = error.localizedDescription
                    await timeline.load()
                }
            }
        }
    }
}
