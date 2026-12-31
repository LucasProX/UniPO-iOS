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
    @State private var ballot: Int64?
    private var allowed: Bool { timeline.detail?.joined == true }
    private var requestKey: String {
        "\(timeline.seatEpoch):\(phase == .active):\(mode.rawValue):\(query)"
    }
    init(timeline: GroupTimeline, initial: RoomFindMode, reply: @escaping (RoomLine) -> Void) {
        self.timeline = timeline
        self.reply = reply
        _mode = State(initialValue:initial)
    }

    var body: some View {
        Group {
            if phase != .active { Color(uiColor:.systemBackground) }
            else if allowed {
                List {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:6) {
                            ForEach(RoomFindMode.allCases) { value in
                                Button {
                                    mode = value
                                } label: {
                                    Text(value.title).font(.subheadline.weight(.medium))
                                        .foregroundStyle(mode == value ? UniColor.link : Color.secondary)
                                        .padding(.horizontal,13).padding(.vertical,7)
                                        .background(mode == value ? UniColor.blue.opacity(0.12) : UniColor.paper,in:Capsule())
                                        .frame(minHeight:44)
                                }.buttonStyle(.plain).accessibilityAddTraits(mode == value ? .isSelected : [])
                            }
                        }
                    }.listRowSeparator(.hidden)
                    ForEach(list.rows) { item in searchHit(item) }
                    RoomListTail(list:list,empty:"没有匹配的群消息") { await load(more:$0) }
                }.listStyle(.plain)
                .uniSearchBar(text: $query, prompt: "搜索消息或文件名")
            } else { UniFeedback("已无法查看群历史",systemImage:"lock") }
        }
        .navigationDestination(item:$selected) { id in
            RoomWindowView(group:timeline.id,message:id,reply:timeline.detail?.canSend == true ? reply : nil)
        }
        .navigationDestination(item:$file) { RoomFileViewer(group:timeline.id,message:$0) }
        .navigationDestination(item:$ballot) { RoomPollReader(group:timeline.id,message:$0) }
        .navigationTitle("聊天记录").navigationBarTitleDisplayMode(.inline)
        .onAppear { active = true; revalidateIfNeeded() }
        .onDisappear { active = false }
        .refreshable { await load() }
        .task(id:requestKey) {
            guard phase == .active, !Task.isCancelled else { return }
            list.clear()
            if !query.isEmpty { do { try await Task.sleep(for:.milliseconds(320)) } catch { return } }
            await load()
        }
        .onChange(of:allowed) { _,ok in if !ok { reset() } }
        .onChange(of:timeline.seatEpoch) { _,_ in reset() }
        .onChange(of:phase) { _,next in
            if next == .background { reset() }
            if next == .inactive { list.clear() }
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
        list.clear()
        query = ""
    }

    private func searchHit(_ item: RoomLine) -> some View {
        HStack(alignment:.center,spacing:10) {
            if item.attachment {
                Button { file = item.id } label: {
                    if item.kind == "IMAGE" { RoomPhoto(line:item,compact:true) }
                    else {
                        Image(systemName:"doc.text.fill").font(.title2).foregroundStyle(UniColor.link)
                            .frame(width:48,height:50).background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
                    }
                }.buttonStyle(.plain).accessibilityLabel(item.kind == "IMAGE" ? "查看群聊图片" : "打开群文件")
                    .accessibilityIdentifier("group.history.attachment")
            } else if item.kind == "POLL", !item.withdrawn, item.poll != nil {
                Button { ballot = item.id } label: {
                    Image(systemName:"chart.bar.fill").foregroundStyle(UniColor.violet)
                        .frame(width:48,height:50).background(UniColor.violet.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
                }.buttonStyle(.plain).accessibilityLabel("查看群投票")
                    .accessibilityIdentifier("group.history.poll")
            }
            Button { selected = item.id } label: {
                HStack(alignment:.top,spacing:10) {
                    if !item.attachment && item.kind != "POLL" && !item.withdrawn {
                        UniAvatar(url:item.author.avatarUrl,name:item.author.nickname,size:32,shape:.circle)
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
            }.buttonStyle(.plain).disabled(item.withdrawn)
                .accessibilityElement(children:.combine).accessibilityHint("查看前后消息")
                .accessibilityIdentifier("group.history.context")
        }
    }

    private func load(more: Bool = false, restoring: Bool = false) async {
        guard phase == .active, allowed, !Task.isCancelled else { return }
        let owner = requestKey
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        await list.reload(more:more,preservingWindow:restoring) { token in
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
                    list.clear()
                    await timeline.load()
                }
                throw error
            }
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
                        NavigationLink("查看上下文") { RoomWindowView(group:group,message:message) }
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
                            NavigationLink { RoomPollReader(group:group,message:message) } label: {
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
        .navigationDestination(isPresented:$file) { RoomFileViewer(group:group,message:message) }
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
