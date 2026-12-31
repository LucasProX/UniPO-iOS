import SwiftUI
import UniPOCore
import UniPOUI

/// Search and position are read-only. Entering a live chat is a distinct, explicit action.
struct InboxSearchView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var text = ""
    @State private var kind = InboxContent.all
    @State private var scope: ConversationKind?
    @State private var people = InboxMatches(.direct)
    @State private var groups = InboxMatches(.groups)
    @State private var revision = UUID()
    @State private var blocked = false
    @FocusState private var focus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var selectionLine

    private var filter: InboxFilter {
        InboxFilter(text:text,kind:kind,sourceType:kind == .poll ? nil : scope?.rawValue)
    }
    private struct Lookup: Equatable {
        let filter: InboxFilter
        let active: Bool
        let revision: UUID
    }
    private var query: Lookup {
        Lookup(filter:filter,active:phase == .active && auth.isAuthenticated && !blocked,revision:revision)
    }

    var body: some View {
        VStack(spacing:0) {
            controls.padding(.horizontal,16)
            Divider()
            if phase != .active || blocked { Color(uiColor:.systemBackground) }
            else if showSources { sourceShortcuts }
            else if !filter.valid {
                UniFeedback("请检查关键词",systemImage:"text.magnifyingglass",
                            description:Text("请使用 60 个字符以内的关键词。"))
            } else {
                ScrollView {
                    results.padding(.horizontal,18)
                }
                .scrollDismissesKeyboard(.immediately)
                .refreshable { refresh() }
            }
        }
        .overlay { if phase != .active || blocked { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .background(UniColor.surface)
        .navigationTitle("搜索消息").navigationBarTitleDisplayMode(.inline)
        .onAppear { if text.isEmpty && kind == .all && scope == nil { focus = true } }
        .task(id:query) { await search(query) }
        .onChange(of:kind) { _,next in
            focus = false
            if next == .poll { scope = nil }
        }
        .onChange(of:scope) { _,_ in focus = false }
        .onChange(of:phase) { _,next in
            if next == .background { people.reset(); groups.reset(); text = ""; scope = nil; kind = .all }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in
            blocked = true
            people.reset(); groups.reset()
            dismiss()
        }
        .onChange(of:auth.profile?.schoolId) { _,_ in
            blocked = true
            people.reset(); groups.reset()
            dismiss()
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { note in
            guard let item = note.object as? FileWithdrawal else { return }
            people.withdraw(thread:item.conversation,message:item.message)
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in people.scheduleRecheck() }
        .onReceive(NotificationCenter.default.publisher(for:.unipoRelationshipsChanged)) { _ in
            people.scheduleRecheck()
            groups.scheduleRecheck()
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if filter.includes(.groups) { groups.scheduleRecheck() }
        }
    }

    private var showSources: Bool { filter.text.isEmpty && kind == .all && scope == nil }

    private var controls: some View {
        VStack(spacing:5) {
            HStack(spacing:6) {
                HStack(spacing:9) {
                    Image(systemName:"magnifyingglass").foregroundStyle(UniColor.secondary)
                        .accessibilityHidden(true)
                    TextField("同学、群名、内容或文件名",text:$text)
                        .focused($focus).submitLabel(.search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onSubmit { focus = false; refresh() }
                    if !text.isEmpty {
                        Button { text = ""; focus = true } label: {
                            Image(systemName:"xmark.circle.fill").foregroundStyle(UniColor.secondary)
                                .frame(width:44,height:44).contentShape(Rectangle())
                        }.buttonStyle(TactileButton()).accessibilityLabel("清除关键词")
                    }
                }
                .padding(.leading,13).padding(.trailing,text.isEmpty ? 12 : 0).frame(minHeight:44)
                .background(UniColor.paper,in:RoundedRectangle(cornerRadius:UniRadius.control,style:.continuous))
                .overlay {
                    RoundedRectangle(cornerRadius:UniRadius.control,style:.continuous)
                        .strokeBorder(focus ? UniColor.link : Color.clear,lineWidth:1).allowsHitTesting(false)
                }
                .animation(reduced ? nil : UniMotion.feedback,value:focus)
                if kind != .poll, !showSources { sourceMenu }
            }
            contentTypes
            if let scope, kind != .poll {
                Button { self.scope = nil } label: {
                    HStack {
                        Label("只看" + scope.name + "的私信",systemImage:scope.icon)
                        Spacer()
                        Image(systemName:"xmark.circle.fill")
                    }.font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
                        .frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(TactileButton(scale:0.985)).accessibilityHint("清除来源筛选")
            }
        }
    }

    private var contentTypes: some View {
        Group {
            if size >= .xxLarge {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) { typeButtons }
                        .onChange(of:kind,initial:true) { previous,current in
                            withAnimation(reduced || previous == current ? nil : UniMotion.change) {
                                proxy.scrollTo(current,anchor:.center)
                            }
                        }
                }
            } else {
                typeButtons
            }
        }
        .sensoryFeedback(.selection,trigger:kind)
        .animation(reduced ? nil : UniMotion.change,value:kind)
    }

    private var typeButtons: some View {
        HStack(spacing:4) {
            category(.all,"bubble.left.and.bubble.right","all")
            category(.photo,"photo","photos")
            category(.file,"folder","files")
            category(.poll,"chart.bar","polls")
        }
    }

    private func category(_ value: InboxContent, _ icon: String, _ id: String) -> some View {
        let selected = kind == value
        return Button { focus = false; kind = value } label: {
            VStack(spacing:6) {
                Image(systemName:icon).font(.system(size:19,weight:selected ? .semibold : .regular))
                    .frame(height:23)
                Text(value.label).font(.footnote.weight(selected ? .semibold : .regular))
                    .fixedSize(horizontal:true,vertical:false)
            }
            .foregroundStyle(selected ? UniColor.link : UniColor.secondary)
            .padding(.horizontal,6).padding(.vertical,10)
            .frame(minWidth:44,maxWidth:.infinity,minHeight:44)
            .overlay(alignment:.bottom) {
                if selected {
                    Capsule().fill(UniColor.link).frame(width:20,height:2.5)
                        .matchedGeometryEffect(id:"kind",in:selectionLine)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.98))
        .accessibilityLabel(value.label).accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("inbox.search." + id).id(value)
    }

    private var sourceShortcuts: some View {
        ScrollView {
            ChatSourceChoices { value in focus = false; scope = value }
                .padding(.horizontal,20)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var sourceMenu: some View {
        UniMenu {
            UniMenuOption("全部来源",systemImage:scope == nil ? "checkmark" : "bubble.left.and.bubble.right") { scope = nil }
                .accessibilityAddTraits(scope == nil ? .isSelected : [])
            ForEach(ConversationKind.allCases) { value in
                UniMenuOption(value.name,systemImage:scope == value ? "checkmark" : value.icon) { scope = value }
                    .accessibilityAddTraits(scope == value ? .isSelected : [])
            }
        } label: {
            HStack(spacing:5) {
                Image(systemName:scope == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(.title3)
            }.foregroundStyle(scope == nil ? UniColor.secondary : UniColor.link)
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel("按私信来源筛选").accessibilityValue(scope?.name ?? "全部来源")
    }

    private var results: some View {
        let direct = filter.includes(.direct) && !finishedEmpty(people)
        let rooms = filter.includes(.groups) && !finishedEmpty(groups)
        return LazyVStack(alignment:.leading,spacing:0) {
            if direct { section(people,title:"私信") }
            if rooms { section(groups,title:"群聊") }
            if !direct && !rooms {
                UniFeedback("没有匹配的消息",systemImage:"text.magnifyingglass",
                            description:Text("试试其他关键词，或换个筛选条件。"))
            }
        }
    }

    private func finishedEmpty(_ page: InboxMatches) -> Bool {
        page.filter == filter && page.items.isEmpty && page.fetched && !page.loading &&
            !page.hasMore && page.issue == nil
    }

    @ViewBuilder private func section(_ page: InboxMatches, title: String) -> some View {
        let current = filter
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.secondary)
            .padding(.top,15).padding(.bottom,2).accessibilityAddTraits(.isHeader)
        if page.filter != current {
            UniBusy().frame(minHeight:44)
        } else {
            ForEach(page.items) { hit in
                NavigationLink {
                    InboxHitDestination(hit:hit)
                } label: { SearchChatCell(hit:hit,term:current.text) }
                .buttonStyle(TactileButton(scale:0.99)).accessibilityHint(hit.messageId == nil ? "核对会话" : "查看前后消息")
                .accessibilityIdentifier("inbox.search.\(hit.theme == nil ? "direct" : "group").\(hit.id)")
                Divider().padding(.leading,57)
            }
            if page.loading {
                UniBusy().frame(maxWidth:.infinity,minHeight:46)
            } else if let issue = page.issue {
                Button(issue) { Task { await page.search(current,more:page.hasMore) } }
                    .font(.subheadline).frame(minHeight:44)
            } else if page.hasMore {
                Button(page.items.isEmpty ? "继续查找更早的会话" : "更多\(title)") {
                    Task { await page.search(current,more:true) }
                }.font(.subheadline).frame(minHeight:44)
            }
        }
    }

    private func refresh() {
        people.reset(); groups.reset()
        revision = UUID()
    }

    private func search(_ captured: Lookup) async {
        guard captured == query, !Task.isCancelled else { return }
        // A transient interruption hides both panes without resetting the last verified pages.
        if phase == .inactive { return }
        if captured.active && captured.filter.valid &&
            (!captured.filter.includes(.direct) || (people.filter == captured.filter && people.fetched)) &&
            (!captured.filter.includes(.groups) || (groups.filter == captured.filter && groups.fetched)) {
            people.scheduleRecheck()
            groups.scheduleRecheck()
            return
        }
        people.reset(); groups.reset()
        guard captured.active, captured.filter.valid else { return }
        do { try await Task.sleep(for:.milliseconds(265)) } catch { return }
        guard captured == query, !Task.isCancelled else { return }
        async let direct: Void = people.search(captured.filter)
        async let rooms: Void = groups.search(captured.filter)
        _ = await (direct,rooms)
    }
}

private struct SearchChatCell: View {
    let hit: InboxHit
    let term: String
    @Environment(\.dynamicTypeSize) private var size
    private var label: String {
        if hit.sourceType == "RESOURCE", hit.kind == "TEXT" { return "圈内文件" }
        switch hit.kind {
        case "FILE": return ""
        case "IMAGE": return "照片"
        case "POLL": return "群投票"
        case "NAME": return hit.theme == nil ? "匹配同学" : "匹配群名或群号"
        default: return ""
        }
    }
    private var fileTitle: String {
        let prefix = "[文件] "
        if hit.excerpt.hasPrefix(prefix), hit.excerpt.count > prefix.count {
            return String(hit.excerpt.dropFirst(prefix.count))
        }
        return hit.excerpt.isEmpty ? "文件" : hit.excerpt
    }

    var body: some View {
        Group {
            if hit.kind == "FILE" { fileResult }
            else { conversationResult }
        }
        .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,14).contentShape(Rectangle())
        .accessibilityElement(children:.combine)
    }

    private var fileResult: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10))
            : AnyLayout(HStackLayout(spacing:12))
        return layout {
            ChatFileGlyph(mime:nil,height:52).frame(width:45)
            VStack(alignment:.leading,spacing:8) {
                ChatHitText(text:fileTitle,term:term).font(.body.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                HStack(spacing:7) {
                    if let theme = hit.theme { RoomIcon(theme:theme,size:23,avatarURL:hit.avatarUrl) }
                    else { UniAvatar(url:hit.avatarUrl,name:hit.title,size:23,shape:.circle) }
                    Text(verbatim:hit.title).lineLimit(size.isAccessibilitySize ? nil : 1)
                    if !size.isAccessibilitySize {
                        Spacer(minLength:0)
                        Text(MessageTimeline.label(hit.matchedAt)).font(.caption.monospacedDigit()).fixedSize()
                    }
                }.font(.footnote).foregroundStyle(UniColor.secondary)
                if size.isAccessibilitySize {
                    Text(MessageTimeline.label(hit.matchedAt)).font(.caption).foregroundStyle(UniColor.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !size.isAccessibilitySize {
                Image(systemName:"chevron.forward").font(.caption.weight(.medium))
                    .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
            }
        }.multilineTextAlignment(.leading)
    }

    private var conversationResult: some View {
        HStack(spacing:12) {
            if let theme = hit.theme { RoomIcon(theme:theme,size:45,avatarURL:hit.avatarUrl) }
            else { UniAvatar(url:hit.avatarUrl,name:hit.title,size:45,shape:.circle) }
            VStack(alignment:.leading,spacing:6) {
                ChatMomentHeading(name:hit.title,time:hit.matchedAt,term:term)
                if !label.isEmpty {
                    Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                if !hit.excerpt.isEmpty {
                    ChatHitText(text:hit.excerpt,term:term)
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(size.isAccessibilitySize ? 4 : 2)
                }
            }
        }
    }
}

private struct InboxHitDestination: View {
    let hit: InboxHit
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var thread: ConversationView?
    @State private var verifiedRoom: CampusRoom?
    @State private var issue: String?
    @State private var run = UUID()
    @State private var chat = false
    @State private var room = false

    var body: some View {
        Group {
            if phase != .active { Color(uiColor:.systemBackground) }
            else if hit.theme != nil, let message = hit.messageId {
                RoomWindowView(group:hit.id,message:message,enter:{ room = true })
            } else if let verifiedRoom {
                VStack(spacing:14) {
                    RoomIcon(theme:verifiedRoom.theme,size:81,avatarURL:verifiedRoom.avatarUrl)
                    Text(verifiedRoom.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    Text("\(verifiedRoom.memberCount) 人").font(.subheadline).foregroundStyle(.secondary)
                    Button("进入群聊") { room = true }.buttonStyle(UniAction(primary:true))
                }.padding(22)
            } else if let thread {
                if let message = hit.messageId { ChatMoment(thread:thread,anchorId:message,enter:{ chat = true }) }
                else {
                    VStack(spacing:14) {
                        UniAvatar(url:thread.peer.avatarUrl,name:thread.peer.nickname,size:81,shape:.circle)
                        Text(thread.peer.nickname).font(.title2.weight(.semibold))
                        Button("进入私信") { chat = true }.buttonStyle(UniAction(primary:true))
                    }
                }
            } else if let issue {
                UniErrorState(issue) { Task { await load() } }
            } else { UniLoadingState("正在核对会话…") }
        }
        .fullScreenCover(isPresented:$chat) {
            if let thread { MessagesView(initialConversation:thread).environment(auth) }
            else { CampusPageUnavailable("当前无法进入会话") }
        }
        .navigationDestination(isPresented:$room) { CampusGroupChat(id:hit.id) }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if hit.theme != nil, hit.messageId == nil, !room { Task { await load() } }
        }
        .onChange(of:auth.profile?.schoolId) { _,_ in
            run = UUID(); verifiedRoom = nil; thread = nil; chat = false; room = false; dismiss()
        }
        .onChange(of:auth.authenticationRevision) { _,_ in run = UUID(); verifiedRoom = nil; thread = nil; chat = false; room = false; dismiss() }
        .onChange(of:phase) { _,next in
            if next == .background { run = UUID(); verifiedRoom = nil; thread = nil; chat = false; room = false; dismiss() }
            if next == .active, !room, !chat { Task { await load() } }
        }
        .onCampusBlock(auth) { event in
            if event.blocked && event.uid == hit.uid { run = UUID(); thread = nil; chat = false; dismiss() }
        }
    }
    private func load() async {
        guard phase == .active, hit.theme == nil || hit.messageId == nil else { return }
        let revision = auth.authenticationRevision, token = UUID()
        run = token
        issue = nil
        thread = nil
        verifiedRoom = nil
        do {
            if hit.theme != nil {
                let info = try await APIClient.shared.groupDetail(hit.id)
                guard !Task.isCancelled, revision == auth.authenticationRevision, token == run else { return }
                guard info.room.id == hit.id, info.joined, info.me?.id == auth.profile?.id else { throw URLError(.cannotParseResponse) }
                verifiedRoom = info.room
                return
            }
            let value = try await APIClient.shared.conversation(id:hit.id)
            guard !Task.isCancelled, revision == auth.authenticationRevision, token == run else { return }
            guard value.id == hit.id, value.peer.uid == hit.uid else { throw URLError(.cannotParseResponse) }
            thread = value
        } catch {
            if !Task.isCancelled, token == run { verifiedRoom = nil; issue = "会话已变化，暂时无法定位。" }
        }
    }
}
