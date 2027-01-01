import SwiftUI
import UniPOCore
import UniPOUI

enum RoomFindMode: String, Identifiable, CaseIterable {
    case all = "ALL", mentions = "MENTIONS", files = "FILES", photos = "PHOTOS", polls = "POLLS", mine = "MINE"
    var id: Self { self }
    var title: String {
        switch self {
        case .all: return "全部"
        case .mentions: return "@我"
        case .files: return "文件"
        case .photos: return "照片"
        case .polls: return "投票"
        case .mine: return "我发的"
        }
    }
}

struct RoomFinder: View {
    let timeline: GroupTimeline
    let reply: (RoomLine) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @State private var mode: RoomFindMode
    @State private var query = ""
    @State private var list = CommunityList<RoomLine>()
    @State private var active = false
    @State private var recheck = false
    @State private var selected: Int64?
    @State private var file: Int64?
    @State private var expandedFile: Int64?
    @State private var lastWindow: String?
    @State private var ballot: Int64?
    private var allowed: Bool { timeline.detail?.joined == true }
    private var windowKey: String {
        "\(timeline.id):\(timeline.seatEpoch):\(mode.rawValue):\(query)"
    }
    private var requestKey: String { "\(phase == .active):\(windowKey)" }
    init(timeline: GroupTimeline, initial: RoomFindMode, reply: @escaping (RoomLine) -> Void) {
        self.timeline = timeline
        self.reply = reply
        _mode = State(initialValue:initial)
    }

    var body: some View {
        Group {
            if phase != .active { Color(uiColor:.systemBackground) }
            else if allowed {
                VStack(spacing:0) {
                    UniChoiceBar("群消息内容",selection:$mode,values:RoomFindMode.allCases) { $0.title }
                        .padding(.horizontal,14)
                        .sensoryFeedback(.selection,trigger:mode)
                    Divider()
                    UniDirectory {
                        ForEach(list.rows) { item in
                            if (mode == .files || mode == .photos), item.attachment {
                                attachmentRow(item)
                            } else {
                                searchHit(item)
                            }
                        }
                        RoomListTail(list:list,empty:emptyTitle) { await load(more:$0) }
                    }
                }
                .background(UniColor.surface)
                .uniSearchBar(text: $query, prompt: "搜索消息或文件名")
            } else { UniFeedback("已无法查看群历史",systemImage:"lock") }
        }
        .uniNavigationDestination(item:$selected) { id in
            RoomWindowView(group:timeline.id,message:id,reply:timeline.detail?.canSend == true ? reply : nil)
        }
        .uniNavigationDestination(item:$file) { RoomFileViewer(group:timeline.id,message:$0) }
        .uniNavigationDestination(item:$ballot) { RoomPollReader(group:timeline.id,message:$0) }
        .navigationTitle("聊天记录").navigationBarTitleDisplayMode(.inline)
        .onAppear { active = true; revalidateIfNeeded() }
        .onDisappear { active = false }
        .refreshable { await load() }
        .task(id:requestKey) {
            guard phase == .active, allowed, !Task.isCancelled else { return }
            let restoring = lastWindow == windowKey
            lastWindow = windowKey
            // Returning from preview still reauthorizes every file. Keep the
            // number of pages, never a cached title, thumbnail or old cursor.
            list.clear(preservingWindow: restoring)
            if !query.isEmpty { do { try await Task.sleep(for:.milliseconds(320)) } catch { return } }
            await load(restoring: restoring)
        }
        .onChange(of: windowKey) { _, _ in expandedFile = nil }
        .onChange(of:allowed) { _,ok in if !ok { reset() } }
        .onChange(of:timeline.seatEpoch) { _,_ in reset() }
        .onChange(of:phase) { _,next in
            if next == .background { reset() }
            if next == .inactive { list.clear(preservingWindow: true) }
        }
        .onChange(of:list.loading) { _,busy in if !busy { revalidateIfNeeded() } }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            guard allowed, phase == .active else { return }
            recheck = true
            revalidateIfNeeded()
        }
    }

    // One pending refresh handles every change that arrived while paging.
    // Constant room traffic must not keep cancelling an authorized read.
    private func revalidateIfNeeded() {
        guard recheck, phase == .active, allowed, active, !list.loading else { return }
        recheck = false
        Task { await load(restoring:true) }
    }

    private func reset() {
        recheck = false
        selected = nil
        ballot = nil
        file = nil
        expandedFile = nil
        lastWindow = nil
        list.clear()
        query = ""
    }

    private var emptyTitle: String {
        if !query.isEmpty { return "没有匹配的群消息" }
        switch mode {
        case .files: return "还没有可查看的群文件"
        case .photos: return "还没有可查看的群照片"
        case .polls: return "群里还没人发起投票"
        case .mentions: return "还没有人 @ 你"
        case .mine: return "你还没在这个群里发过消息"
        case .all: return "还没有可查看的群消息"
        }
    }

    // The file and the original conversation are separate actions. In the
    // document browser the name itself opens the file, not the conversation.
    private func attachmentRow(_ item: RoomLine) -> some View {
        let photo = item.kind == "IMAGE"
        let title = photo ? "照片" : (item.fileName ?? "群文件")
        let format = CampusDocumentFormat(mime: item.contentType)
        let tone: UniInsetAccent = photo ? .peach : format.tone
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10))
            : AnyLayout(HStackLayout(spacing:14))
        return VStack(alignment:.leading,spacing:0) {
            Button { file = item.id } label: {
                layout {
                    if photo { RoomPhoto(line:item,compact:true) }
                    else { ChatFileGlyph(mime:item.contentType,height:53) }
                    VStack(alignment:.leading,spacing:6) {
                        ChatHitText(text:title,term:query,compact:true)
                            .font(.body.weight(.semibold)).foregroundStyle(UniColor.ink)
                            .lineLimit(size.isAccessibilitySize || expandedFile == item.id ? nil : 2)
                        Text(RoomDocumentCard.size(item.sizeBytes) + " · " + MessageTimeline.label(item.sentAt))
                            .font(.footnote).foregroundStyle(UniColor.secondary)
                        if !item.content.isEmpty && expandedFile != item.id {
                            ChatHitText(text:item.content,term:query).lineLimit(size.isAccessibilitySize ? nil : 2)
                                .font(.subheadline).foregroundStyle(UniColor.inkSoft)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if !size.isAccessibilitySize {
                        Image(systemName:"chevron.forward").font(.footnote.weight(.medium))
                            .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
                    }
                }
                .multilineTextAlignment(.leading).frame(maxWidth:.infinity,minHeight:48,alignment:.leading)
                .padding(.top,9).padding(.bottom,6).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale:0.99))
            .accessibilityElement(children:.combine)
            .accessibilityLabel((photo ? "查看群聊图片" : "打开群文件，" + title) + "，" + item.author.name)
            .accessibilityValue(RoomDocumentCard.size(item.sizeBytes) + "，" + MessageTimeline.label(item.sentAt))
            .accessibilityIdentifier("group.history.attachment")
            FileFacts(expanded: expandedFile == item.id, tone: tone,
                      title: "来自 " + (timeline.detail?.room.title ?? "群聊"),
                      subtitle: item.content, time: ActivityTime.short(item.sentAt),
                      type: photo ? "JPEG 照片" : format.title, identifier: "group.history.details")
                .padding(.vertical, expandedFile == item.id ? 5 : 0)
            attachmentActions(item)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .uniInsetCard(tone)
        .listRowSeparator(.hidden)
    }

    private func attachmentActions(_ item: RoomLine) -> some View {
        let row = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                  : AnyLayout(HStackLayout(spacing: 8))
        let controls = size >= .accessibility2 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                                : AnyLayout(HStackLayout(spacing: 15))
        return row {
            HStack(spacing: 7) {
                UniAvatar(url: item.author.avatarUrl, name: item.author.nickname, size: 24, shape: .circle)
                    .accessibilityHidden(true)
                Text(verbatim: item.author.name).lineLimit(size.isAccessibilitySize ? nil : 1)
                    .font(.footnote).foregroundStyle(UniColor.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            controls {
                FileInfoToggle(id: item.id, selection: $expandedFile, identifier: "group.history.disclosure",
                               kind: item.kind == "IMAGE" ? "照片" : "文件")
                Button { selected = item.id } label: {
                    Label("定位消息", systemImage: "scope")
                        .font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale: 0.985))
                .accessibilityHint("查看前后消息")
                .accessibilityIdentifier("group.history.context")
            }
            .fixedSize(horizontal: size < .xxLarge, vertical: true)
        }
    }

    private func searchHit(_ item: RoomLine) -> some View {
        HStack(alignment:.center,spacing:10) {
            if item.attachment {
                Button { file = item.id } label: {
                    if item.kind == "IMAGE" { RoomPhoto(line:item,compact:true) }
                    else {
                        ChatFileGlyph(mime:item.contentType,height:48)
                            .frame(width:48,height:54).contentShape(Rectangle())
                    }
                }.buttonStyle(TactileButton()).accessibilityLabel(item.kind == "IMAGE" ? "查看群聊图片" : "打开群文件")
                    .accessibilityIdentifier("group.history.attachment")
            } else if item.kind == "POLL", !item.withdrawn, item.poll != nil {
                Button { ballot = item.id } label: {
                    Image(systemName:"chart.bar.fill").font(.title3).foregroundStyle(UniColor.link)
                        .frame(width:48,height:50).background(UniColor.link.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
                }.buttonStyle(TactileButton()).accessibilityLabel("查看群投票")
                    .accessibilityIdentifier("group.history.poll")
            }
            Button { selected = item.id } label: {
                HStack(alignment:.top,spacing:10) {
                    if !item.attachment && item.kind != "POLL" && !item.withdrawn {
                        UniAvatar(url:item.author.avatarUrl,name:item.author.nickname,size:40,shape:.circle)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment:.leading,spacing:7) {
                        if item.withdrawn { Text("消息已撤回").foregroundStyle(.secondary) }
                        else {
                            ChatMomentHeading(name:item.author.name,time:item.sentAt)
                            if item.attachment {
                                ChatHitText(text:item.kind == "IMAGE" ? "照片" : item.fileName ?? "群文件",
                                            term:query,compact:true).font(.subheadline.weight(.medium))
                                if !item.content.isEmpty { ChatHitText(text:item.content,term:query) }
                                Text(RoomDocumentCard.size(item.sizeBytes)).font(.caption).foregroundStyle(.secondary)
                            } else if let card = CampusCard(message:item.content,space:CardEnvironment.space), item.kind == "TEXT" {
                                ChatHitText(text:card.label + " · " + card.title,term:query)
                            } else {
                                ChatHitText(text:item.content,term:query)
                            }
                        }
                    }.lineLimit(size.isAccessibilitySize ? 5 : 3).multilineTextAlignment(.leading)
                }.padding(.vertical,6).frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(TactileButton(scale:0.99)).disabled(item.withdrawn)
                .accessibilityElement(children:.combine).accessibilityHint("查看前后消息")
                .accessibilityIdentifier("group.history.context")
        }
    }

    private func load(more: Bool = false, restoring: Bool = false) async {
        guard phase == .active, allowed, !Task.isCancelled else { return }
        let owner = requestKey
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let applied = await list.applyWindow(more: more, preservingWindow: restoring) { token in
            guard term.utf16.count <= 60 else { throw ToolIssue("关键词最多 60 字") }
            do {
                let response = term.isEmpty
                    ? try await APIClient.shared.roomLines(timeline.id,kind:mode.rawValue,cursor:token)
                    : try await APIClient.shared.roomSearch(timeline.id,kind:mode.rawValue,text:term,cursor:token)
                guard owner == requestKey, !Task.isCancelled, allowed else { throw CancellationError() }
                guard response.items.allSatisfy({ item in
                    guard item.id > 0, item.groupId == timeline.id else { return false }
                    if item.withdrawn { return mode == .all && term.isEmpty && item.kind == "WITHDRAWN" }
                    switch mode {
                    case .all: return true
                    case .photos: return item.kind == "IMAGE"
                    case .files: return item.kind == "FILE"
                    case .polls: return item.kind == "POLL"
                    case .mine: return item.mine
                    case .mentions: return item.mentionsMe
                    }
                }) else { throw URLError(.cannotParseResponse) }
                return response
            } catch {
                if owner == requestKey, allowed, !Task.isCancelled, GroupTimeline.denied(error) {
                    expandedFile = nil
                    list.clear()
                    await timeline.load()
                }
                throw error
            }
        }
        if applied, !Task.isCancelled, allowed, owner == requestKey, let open = expandedFile,
           !list.rows.contains(where: { $0.id == open && $0.attachment }) {
            expandedFile = nil
        }
    }
}

struct RoomMessageView: View {
    let group: Int64
    let message: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var item: RoomLine?
    @State private var route: CampusDestination?
    @State private var issue: String?
    @State private var file = false
    @State private var revision = UUID()

    var body: some View {
        Group {
            if phase == .background { Color(uiColor:.systemBackground) }
            else if let issue { UniErrorState(issue) { Task { await load() } } }
            else if let item, !item.withdrawn {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        UserProfileLink(uid:item.author.uid,name:item.author.nickname) {
                            HStack {
                                UniAvatar(url:item.author.avatarUrl,name:item.author.nickname,size:40,shape:.circle)
                                RoomAuthorName(author:item.author)
                                Spacer()
                                Text(MessageTimeline.label(item.sentAt)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        UniNavigationLink("查看上下文") { RoomWindowView(group:group,message:message) }
                        if let reply = item.visibleReply {
                            Text(reply.author + " · " + reply.summary).font(.subheadline).foregroundStyle(.secondary)
                        } else if item.replyMissing { Text("原消息不可见").font(.footnote).foregroundStyle(.secondary) }
                        if item.attachment {
                            Button { file = true } label: {
                                if item.kind == "IMAGE" { RoomPhoto(line:item) }
                                else { RoomDocumentCard(line:item) }
                            }.buttonStyle(.plain)
                        }
                        if item.kind == "POLL", let poll = item.poll {
                            UniNavigationLink { RoomPollReader(group:group,message:message) } label: {
                                RoomPollTile(title:item.content,poll:poll)
                            }.buttonStyle(.plain)
                        } else if let card = CampusCard(message:item.content,space:CardEnvironment.space) {
                            CampusMessageCard(card:card,route:$route)
                        } else {
                            Text(verbatim:item.content).textSelection(.enabled).lineSpacing(5)
                        }
                    }.padding(18)
                }
            } else if item != nil { UniFeedback("消息已撤回",systemImage:"arrow.uturn.left") }
            else { UniBusy() }
        }
        .navigationTitle("消息详情").navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(isPresented:$file) { RoomFileViewer(group:group,message:message) }
        .campusPage($route)
        .task(id:auth.authenticationRevision) { item = nil; await load() }
        .onChange(of:phase) { _,new in if new == .active { Task { await load() } } }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if phase == .active { Task { await load() } }
        }
    }
    private func load() async {
        let key = UUID(), owner = auth.authenticationRevision
        revision = key
        issue = nil
        do {
            let value = try await APIClient.shared.roomLine(group,message:message)
            guard !Task.isCancelled, key == revision, owner == auth.authenticationRevision else { return }
            guard value.groupId == group, value.id == message else { throw URLError(.badServerResponse) }
            item = value
        } catch {
            if !Task.isCancelled, revision == key, owner == auth.authenticationRevision {
                item = nil; route = nil; file = false; issue = error.localizedDescription
            }
        }
    }
}
