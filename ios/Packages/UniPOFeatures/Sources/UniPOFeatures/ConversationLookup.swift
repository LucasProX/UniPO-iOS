import SwiftUI
import UniPOCore
import UniPOUI

enum ConversationKind: String, CaseIterable, Identifiable {
    case market = "MARKET", post = "POST", group = "CIRCLE", resource = "RESOURCE", room = "GROUP"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .market: return "闲置咨询"
        case .post: return "校园 PO"
        case .group: return "圈内话题"
        case .resource: return "圈内文件"
        case .room: return "群内私信"
        }
    }
    var icon: String {
        switch self {
        case .market: return "bag"
        case .post: return "text.bubble"
        case .group: return "number"
        case .resource: return "doc.text"
        case .room: return "person.2"
        }
    }
    var filterTitle: String {
        switch self {
        case .market: return "仅此商品"
        case .post: return "仅此 PO"
        case .group: return "仅此话题"
        case .resource: return "仅此文件"
        case .room: return "仅此群聊"
        }
    }
    var tint: Color { UniColor.link }
}

/// Filter in place. Choosing a source never enters a thread or marks it read.
struct ChatSourceChoices: View {
    let choose: (ConversationKind) -> Void

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Text("按私信来源查找").font(.subheadline.weight(.medium)).foregroundStyle(UniColor.secondary)
                .padding(.vertical,14).accessibilityAddTraits(.isHeader)
            ForEach(ConversationKind.allCases) { value in
                Button { choose(value) } label: {
                    HStack(spacing:13) {
                        Image(systemName:value.icon).font(.title3).foregroundStyle(UniColor.link)
                            .frame(width:32,height:32).accessibilityHidden(true)
                        Text(value.name).foregroundStyle(UniColor.ink)
                        Spacer()
                        Image(systemName:"chevron.forward").font(.footnote.weight(.medium))
                            .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
                    }.frame(minHeight:54).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.99))
                .accessibilityIdentifier("inbox.source." + value.rawValue)
                Divider().padding(.leading,45)
            }
        }
    }
}

struct ChatHitText: View {
    let text: String
    let term: String
    var compact = false
    @Environment(\.dynamicTypeSize) private var size

    private var excerpt: AttributedString {
        let value = ChatExcerpt(text,term:term,compact:compact || size.isAccessibilitySize)
        var result = AttributedString(value.before)
        if !value.match.isEmpty {
            var hit = AttributedString(value.match)
            hit.swiftUI.foregroundColor = UniColor.link
            hit.inlinePresentationIntent = .stronglyEmphasized
            result.append(hit)
        }
        result.append(AttributedString(value.after))
        return result
    }

    var body: some View {
        Text(excerpt)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal:false,vertical:true)
    }
}

struct SourceTitle: View {
    let source: MessageSource
    var term = ""
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            let label = Label {
                ChatHitText(text:source.label,term:term,compact:true)
            } icon: { Image(systemName:source.symbol) }
            if let cents = source.priceCents, source.type == "MARKET" {
                let price = Text(cents == 0 ? "免费送" : CampusMoney.price(cents))
                    .monospacedDigit().fontWeight(.semibold)
                    .accessibilityLabel("当时标价" + (cents == 0 ? "免费送" : CampusMoney.price(cents)))
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:9) { label; price }.fixedSize(horizontal:true,vertical:false)
                    VStack(alignment:.leading,spacing:3) { label; price }
                }
            } else {
                label.lineLimit(size.isAccessibilitySize ? nil : 2)
            }
            ChatHitText(text:source.title,term:term,compact:true).foregroundStyle(.primary)
                .font(.subheadline.weight(.medium)).lineLimit(size.isAccessibilitySize ? nil : 2)
        }
        .foregroundStyle(source.tint)
        .font(.caption.weight(.medium))
        .accessibilityElement(children: .combine)
    }
}

/// A single reference lives on the initiating bubble. The list continues to describe people.
struct SourceButton: View {
    let source: MessageSource
    @Binding var route: CampusDestination?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button { route = source.route } label: {
            Group {
                switch source.type {
                case "MARKET": product
                case "RESOURCE": document
                case "GROUP", "CIRCLE": community
                default: publication
                }
            }
            .frame(maxWidth:typeSize.isAccessibilitySize ? .infinity : 294,alignment:.leading)
            .padding(12)
            .uniInsetCard(source.insetTone, radius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(TactileButton(scale:0.985)).disabled(source.route == nil)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children:.combine)
        .accessibilityHint(source.type == "RESOURCE" ? "打开原圈文件，需仍有访问权限" : "查看原内容")
    }

    private var document: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment:.leading,spacing:8))
                           : AnyLayout(HStackLayout(spacing:12))
        return layout {
            if !large { UniInsetIcon("doc.text.fill", accent: source.insetTone, size: 43) }
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:source.title)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .lineLimit(large ? nil : 3)
                Text(verbatim:source.route == nil ? "原文件暂不可用" : source.label)
                    .font(.caption.weight(.medium)).foregroundStyle(source.tint)
                    .lineLimit(large ? nil : 2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !large, source.route != nil {
                Image(systemName:"chevron.forward").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }

    private var product: some View {
        let size: CGFloat = typeSize.isAccessibilitySize ? 68 : 76
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            CampusPrivateThumbnail(path:source.thumbnailUrl) {
                UniInsetIcon("bag.fill", accent: source.insetTone, size: size)
            }
            .frame(width:size,height:size)
            .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous)).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:source.title).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal:false,vertical:true)
                if let note = source.itemNote, !note.isEmpty {
                    if typeSize.isAccessibilitySize {
                        Text(verbatim:note).font(.caption).foregroundStyle(UniColor.secondary)
                    } else {
                        ViewThatFits(in:.horizontal) {
                            Text(verbatim:note).font(.caption).foregroundStyle(UniColor.secondary).fixedSize()
                            Color.clear.frame(width:0,height:0)
                        }
                    }
                }
                if let amount = source.priceCents {
                    let price = Text(amount == 0 ? "免费送" : CampusMoney.price(amount))
                        .font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(source.tint)
                    let caption = Text("当时标价").font(.caption).foregroundStyle(UniColor.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) { price; caption }
                            .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 2) {
                            price.lineLimit(1).minimumScaleFactor(0.78)
                            caption
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var community: some View {
        let large = typeSize.isAccessibilitySize
        let name = source.circleName?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let badge = name.isEmpty ? "来自兴趣圈" : "兴趣圈 · " + name
        let layout = large ? AnyLayout(VStackLayout(alignment:.leading,spacing:7)) : AnyLayout(HStackLayout(spacing:11))
        return layout {
            if !large {
                UniInsetIcon(source.type == "GROUP" ? "person.2.fill" : "bubble.left.and.bubble.right.fill",
                             accent: source.insetTone, size: 43)
            }
            VStack(alignment:.leading,spacing:4) {
                Text(source.type == "CIRCLE" ? badge : "来自群聊")
                    .font(.caption.weight(.medium)).foregroundStyle(source.tint).lineLimit(large ? nil : 2)
                Text(verbatim: source.title).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .lineLimit(large ? nil : 2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !large, source.route != nil {
                Image(systemName:"chevron.forward").font(.caption2).foregroundStyle(UniColor.tertiary)
                    .accessibilityHidden(true)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
    private var publication: some View {
        HStack(alignment: .top, spacing: 9) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: source.postKind == "LETTER" ? "envelope.fill" : "quote.opening")
                    .font(.title3.bold()).foregroundStyle(source.insetTone.illustration)
                    .accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:5) {
                Text(source.label)
                    .font(.caption.weight(.medium)).foregroundStyle(source.tint)
                Text(verbatim:source.title).font(.subheadline.weight(.medium)).lineSpacing(3)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3).foregroundStyle(UniColor.ink)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if source.route != nil, !typeSize.isAccessibilitySize {
                Image(systemName:"chevron.forward").font(.caption2).foregroundStyle(UniColor.tertiary)
                    .accessibilityHidden(true)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
}

struct SourceInbox: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    let type: String
    var id: Int64?
    var open: ((ConversationView) -> Void)?
    @Environment(AuthStore.self) private var auth
    @State private var page = CommunityList<ConversationView>()
    @State private var dialog: ConversationView?
    @State private var history: ConversationView?
    @State private var fileDetail: CampusDestination?
    private var kind: ConversationKind { ConversationKind(rawValue: type) ?? .post }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(phase == .active ? page.rows : []) { thread in
                    HStack(spacing: 0) {
                        Button {
                            if let open { open(thread) } else { dialog = thread }
                        } label: { row(thread).padding(.vertical,13).contentShape(Rectangle()) }
                        .buttonStyle(TactileButton(scale:0.99)).accessibilityHint("进入会话")
                        if let source = thread.matchedMessage?.source, let link = source.resourceLink {
                            ResourceDetailButton(source:source,link:link,destination:$fileDetail)
                        }
                        Button { history = thread } label: {
                            Image(systemName:"clock.arrow.circlepath").foregroundStyle(kind.tint)
                                .frame(width:44,height:50).contentShape(Rectangle())
                        }.buttonStyle(TactileButton()).accessibilityLabel("仅看与\(thread.peer.nickname)的相关记录")
                    }
                    Divider().padding(.leading, 57)
                }
                CommunityFooter(page: page, empty: "还没有相关消息", icon: kind.icon) { await load(more: $0) }
            }.padding(.horizontal, 18)
        }
        .navigationTitle(id != nil && kind == .market ? "这件闲置的咨询" : kind.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: TeamViewer(auth)) {
            dialog = nil
            history = nil
            fileDetail = nil
            await load(clear: true)
        }
        .onCampusBlock(auth) { event in
            if event.blocked {
                fileDetail = nil
                if dialog?.peer.uid == event.uid { dialog = nil }
                if history?.peer.uid == event.uid { history = nil }
                page.clear()
            }
            Task { await load(clear:true) }
        }
        .refreshable { await load() }
        .onChange(of:phase) { _,new in
            if new != .active { page.clear() }
            if new == .background { history = nil; dialog = nil; fileDetail = nil }
            if new == .active { Task { await load(clear:true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { _ in
            Task { await load(clear:true) }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in
            if page.fetched { Task { await load(clear:true) } }
        }
        .fullScreenCover(item: $dialog, onDismiss: { Task { await load() } }) {
            MessagesView(initialConversation: $0).environment(auth)
        }
        .campusPage($fileDetail)
        .fullScreenCover(item: $history) { thread in
            SchoolSheet {
                ChatFinder(conversation: thread, kind: kind, item: id == nil ? nil : thread.matchedMessage?.source)
            }.environment(auth)
        }
    }

    private func row(_ thread: ConversationView) -> some View {
        let match = thread.matchedMessage
        return HStack(spacing: 12) {
            UniAvatar(url: thread.peer.avatarUrl, name: thread.peer.nickname, size: 45, shape: .circle)
            VStack(alignment: .leading, spacing: 5) {
                ChatMomentHeading(name:thread.peer.nickname,time:match?.createdAt ?? thread.lastMessageAt)
                if let origin = match?.source { SourceTitle(source: origin) }
                Text(match?.excerpt ?? thread.lastMessage ?? "查看对话")
                    .font(.subheadline).lineLimit(size.isAccessibilitySize ? 4 : 2).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.multilineTextAlignment(.leading).accessibilityElement(children:.combine)
    }

    private func load(more: Bool = false, clear: Bool = false) async {
        guard phase == .active, auth.isAuthenticated, !Task.isCancelled else { page.clear(); return }
        let owner = TeamViewer(auth)
        await page.reload(clear: clear, more: more) { cursor in
            let result = try await APIClient.shared.linkedConversations(type: type, id: id, cursor: cursor)
            guard phase == .active, owner == TeamViewer(auth) else { throw CancellationError() }
            guard result.items.allSatisfy({ $0.matchedMessage?.belongs(to:$0,viewer:owner.user) == true })
            else { throw URLError(.cannotParseResponse) }
            return result.community
        }
    }
}

/// A circle resource is independent of any attachment sent in the same message.
private struct ResourceDetailButton: View {
    let source: MessageSource
    let link: CampusLink
    @Binding var destination: CampusDestination?
    var body: some View {
        Button { destination = .link(link) } label: {
            Image(systemName:"doc.text.magnifyingglass").foregroundStyle(source.tint)
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(TactileButton())
            .accessibilityLabel("查看圈内原文件，" + source.title)
            .accessibilityHint("需要仍有原圈访问权限")
            .accessibilityIdentifier("direct.source.resource")
    }
}

private enum DirectMediaFilter: String, CaseIterable {
    case any = "全部类型", image = "照片", file = "文件"
    var kind: String? {
        switch self {
        case .any: return nil
        case .image: return "IMAGE"
        case .file: return "FILE"
        }
    }
}

struct ChatFinder: View {
    @State private var copied: SocialCopy?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(AuthStore.self) private var auth
    let conversation: ConversationView
    let quote: ((MessageView) -> Void)?
    @State private var scope: String?
    @State private var origin: MessageSource?
    @State private var query = ""
    @State private var media: DirectMediaFilter = .any
    @State private var page = CommunityList<MessageView>()
    @State private var submitted: DirectHistoryQuery?
    @State private var revision = UUID()
    @State private var closed = false
    @State private var moment: Int64?
    @State private var attachment: Int64?
    @State private var fileDetail: CampusDestination?
    private var kind: ConversationKind? { scope.flatMap(ConversationKind.init(rawValue:)) }
    private var filter: DirectHistoryQuery {
        DirectHistoryQuery(conversation.id,text:query,type:origin?.type ?? scope,sourceID:origin?.id,kind:media.kind)
    }
    private var live: Bool { !closed && phase == .active && auth.isAuthenticated }
    private struct Request: Equatable {
        let filter: DirectHistoryQuery
        let revision: UUID
        let live: Bool
        let viewer: TeamViewer
    }
    private var request: Request {
        Request(filter:filter,revision:revision,live:live,viewer:TeamViewer(auth))
    }

    init(conversation: ConversationView, kind: ConversationKind? = nil, item: MessageSource? = nil,
         quote: ((MessageView) -> Void)? = nil) {
        self.quote = quote
        self.conversation = conversation
        _scope = State(initialValue:item?.type ?? kind?.rawValue)
        _origin = State(initialValue:item?.snapshot)
    }

    var body: some View {
        Group {
            if closed { UniFeedback("这段会话已不可用",systemImage:"lock") }
            else if !live { Color(uiColor:.systemBackground) }
            else {
                VStack(spacing:4) {
                    CommunitySearchField(query:$query,placeholder:"消息、文件名、商品或话题")
                        .padding(.horizontal,16).onSubmit { revision = UUID() }
                    filters.padding(.horizontal,16)
                    Divider()
                    results
                }
            }
        }
        .navigationTitle("查找聊天记录").navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(item:$moment) { id in
            ChatMoment(thread:conversation,anchorId:id,quote:quote)
        }
        .uniNavigationDestination(item:$attachment) { id in
            RoomFileViewer(direct:conversation.id,message:id)
        }
        .campusPage($fileDetail)
        .task(id:request) { await search(request) }
        .onChange(of:TeamViewer(auth)) { _,_ in close() }
        .onCampusBlock(auth) { event in
            if event.blocked, event.uid == conversation.peer.uid { close() }
        }
        .onChange(of:phase) { _,new in
            if new == .background { reset() }
            else if new == .inactive { page.clear(preservingWindow:true) }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { note in
            guard let event = note.object as? FileWithdrawal, event.conversation == conversation.id else { return }
            if attachment == event.message { attachment = nil }
            if page.loading || page.rows.contains(where:{ $0.id == event.message }) { invalidate() }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in
            if live { invalidate() }
        }
    }

    private var filters: some View {
        VStack(alignment:.leading,spacing:2) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) {
                    categories.frame(minWidth:174)
                    sourceMenu.fixedSize(horizontal:true,vertical:false)
                }
                VStack(alignment:.leading,spacing:2) { categories; sourceMenu }
            }
            if let origin {
                HStack(spacing:6) {
                    SourceTitle(source:origin).frame(maxWidth:.infinity,alignment:.leading)
                    Button { self.origin = nil } label: {
                        UniBarGlyph(.clear).foregroundStyle(UniColor.secondary)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).accessibilityLabel("移除内容限定")
                }.padding(.leading,12).padding(.vertical,7)
                    .background(UniColor.paper,in:RoundedRectangle(cornerRadius:13,style:.continuous))
                    .padding(.bottom,6)
            }
        }
    }
    @ViewBuilder private var categories: some View {
        UniChoiceBar("内容类型",selection:$media, values: DirectMediaFilter.allCases) { $0.rawValue }
    }
    private var sourceMenu: some View {
        let caption = scope == "REFERENCE" ? "有引用" : kind?.name ?? "全部来源"
        return UniMenu {
            UniMenuOption("全部来源",systemImage:scope == nil ? "checkmark" : "bubble.left.and.bubble.right") { select(nil) }
                .accessibilityAddTraits(scope == nil ? .isSelected : [])
            UniMenuOption("有引用",systemImage:scope == "REFERENCE" ? "checkmark" : "link") { select("REFERENCE") }
                .accessibilityAddTraits(scope == "REFERENCE" ? .isSelected : [])
            Divider()
            ForEach(ConversationKind.allCases) { item in
                UniMenuOption(item.name,systemImage:scope == item.rawValue ? "checkmark" : item.icon) { select(item.rawValue) }
                    .accessibilityAddTraits(scope == item.rawValue ? .isSelected : [])
            }
        } label: {
            Label(caption,systemImage:kind?.icon ?? "line.3.horizontal.decrease.circle")
                .font(.subheadline.weight(.medium)).foregroundStyle(kind?.tint ?? UniColor.link)
                .frame(minHeight:44)
        }.accessibilityLabel("按私信来源筛选").accessibilityValue(caption)
    }

    @ViewBuilder private var results: some View {
        if filter.idle {
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    HStack(spacing:13) {
                        UniAvatar(url:conversation.peer.avatarUrl,name:conversation.peer.nickname,size:44,shape:.circle)
                            .accessibilityHidden(true)
                        Text("与\(conversation.peer.nickname)的聊天记录")
                            .font(.body.weight(.medium)).foregroundStyle(UniColor.ink)
                    }.padding(.vertical,18)
                    Divider()
                    ChatSourceChoices { value in select(value.rawValue) }
                }.padding(.horizontal,20)
            }.scrollDismissesKeyboard(.interactively)
        } else if !filter.valid {
            UniFeedback("请检查查找条件",systemImage:"text.magnifyingglass")
        } else if submitted != filter {
            UniBusy().frame(maxWidth:.infinity,maxHeight:.infinity)
        } else {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(page.rows) { message in
                        result(message)
                        Divider()
                    }
                    CommunityFooter(page:page,empty:"没有相关记录",icon:"text.magnifyingglass") {
                        await load(request,more:$0)
                    }
                }.padding(.horizontal,16)
            }.scrollDismissesKeyboard(.immediately)
        }
    }

    // Independent sibling controls keep a wrapped source title and the entire
    // text area on the "context" action, without a competing parent gesture.
    private func result(_ message: MessageView) -> some View {
        let mine = message.senderId == auth.profile?.id
        let term = filter.text
        return HStack(spacing:0) {
            Button { moment = message.id } label: {
                VStack(alignment:.leading,spacing:8) {
                    HStack(alignment:.top,spacing:9) {
                        UniAvatar(url:mine ? auth.profile?.avatarUrl : conversation.peer.avatarUrl,
                                  name:mine ? "我" : conversation.peer.nickname,size:36,shape:.circle)
                            .copyCompletion($copied, item: message.id)
                            .accessibilityHidden(true)
                        ChatMomentHeading(name:mine ? "我" : conversation.peer.nickname,time:message.createdAt)
                    }
                    VStack(alignment:.leading,spacing:6) {
                        if let source = message.source { SourceTitle(source:source,term:term) }
                        if let file = message.attachment {
                            fileTitle(file,term:term)
                            if !message.content.isEmpty { ChatHitText(text:message.content,term:term) }
                        } else if let card = CampusCard(message:message.content,space:CardEnvironment.space) {
                            ChatHitText(text:card.label + " · " + card.title,term:term)
                        } else {
                            ChatHitText(text:message.content,term:term)
                        }
                    }.font(.body).lineLimit(size.isAccessibilitySize ? 5 : 3)
                        .padding(.leading,size.isAccessibilitySize ? 0 : 45)
                }
                .multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                .padding(.vertical,13).contentShape(Rectangle())
            }.buttonStyle(TactileButton(scale:0.99))
                .accessibilityElement(children:.combine).accessibilityHint("查看前后消息")
                .accessibilityIdentifier("direct.history.context")
                .uniContextMenu(enabled: !message.content.isEmpty) {
                    if !message.content.isEmpty {
                        Button("复制",systemImage:"doc.on.doc") {
                            copied = SocialCopy.write(message.content, item: message.id)
                        }
                    }
                }
            VStack(spacing:2) {
                if let source = message.source, let link = source.resourceLink {
                    ResourceDetailButton(source:source,link:link,destination:$fileDetail)
                }
                if origin == nil, let source = message.source, source.intent.searchable {
                    Button { scope = source.type; origin = source.snapshot } label: {
                        Group {
                            if size < .xxLarge, let kind = ConversationKind(rawValue: source.type) {
                                Text(kind.filterTitle).font(.caption.weight(.medium))
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(UniColor.link.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                                    .fixedSize()
                            } else {
                                Image(systemName: "line.3.horizontal.decrease.circle").font(.title3)
                            }
                        }
                        .foregroundStyle(UniColor.link).frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).accessibilityLabel("只查这条引用")
                        .accessibilityIdentifier("direct.history.filter")
                        .accessibilityHint("保留关键词和内容类型，只查找\(source.title)")
                }
                if let file = message.attachment, file.available {
                    Button { attachment = message.id } label: {
                        Image(systemName:"eye").foregroundStyle(UniColor.link)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).accessibilityLabel(file.image ? "查看原图" : "打开私信文件，" + file.title)
                        .accessibilityIdentifier("direct.history.attachment")
                }
            }
        }
    }

    private func fileTitle(_ file: DirectFile, term: String) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8))
            : AnyLayout(HStackLayout(spacing:11))
        return layout {
            if file.available && !file.image {
                ChatFileGlyph(mime:file.contentType,height:42)
            } else {
                Image(systemName:file.available ? "photo" : "arrow.uturn.backward")
                    .font(.title3).foregroundStyle(UniColor.secondary).accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:4) {
                ChatHitText(text:file.title,term:term,compact:true).font(.subheadline.weight(.medium))
                if file.available {
                    Text(RoomDocumentCard.size(file.sizeBytes ?? 0)).font(.caption).foregroundStyle(UniColor.secondary)
                }
            }
        }.padding(.vertical,5).frame(maxWidth:.infinity,alignment:.leading)
    }

    private func select(_ value: String?) { scope = value; origin = nil }
    private func close() { closed = true; reset() }
    private func reset() {
        page.clear()
        query = ""
        submitted = nil
        origin = nil
        scope = nil
        media = .any
        moment = nil
        attachment = nil
        fileDetail = nil
    }
    private func invalidate() {
        page.clear(preservingWindow:true)
        revision = UUID()
    }
    private func search(_ key: Request) async {
        guard key.live, key == request, !Task.isCancelled else { return }
        let restoring = submitted == key.filter
        page.clear(preservingWindow:restoring)
        submitted = nil
        guard key.filter.valid else { return }
        if !restoring && !key.filter.text.isEmpty {
            do { try await Task.sleep(for:.milliseconds(270)) } catch { return }
        }
        guard key == request, !Task.isCancelled else { return }
        submitted = key.filter
        await load(key,restoring:restoring)
    }
    private func load(_ key: Request, more: Bool = false, restoring: Bool = false) async {
        let criteria = key.filter
        guard key.live, key == request, criteria == submitted, !Task.isCancelled else { return }
        await page.reload(clear:!more,more:more,preservingWindow:restoring) { cursor in
            do {
                let result = try await APIClient.shared.searchChat(conversation.id,text:criteria.text,
                        sourceType:criteria.type,sourceID:criteria.sourceID,cursor:cursor,kind:criteria.kind)
                guard key == request, !Task.isCancelled else { throw CancellationError() }
                guard result.items.allSatisfy({ $0.belongs(to:conversation,viewer:key.viewer.user) }) else {
                    throw URLError(.cannotParseResponse)
                }
                return result.community
            } catch {
                if key == request, !Task.isCancelled, GroupTimeline.denied(error) { close() }
                throw error
            }
        }
    }
}
