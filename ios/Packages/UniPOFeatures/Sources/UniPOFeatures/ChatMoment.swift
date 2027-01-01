import SwiftUI
import UniPOCore
import UniPOUI

struct ChatMomentHeading: View {
    let name: String
    let time: String?
    var term = ""
    var anchor = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let nameLabel = ChatHitText(text:name,term:term,compact:true)
            .font(.subheadline.weight(.semibold)).lineLimit(size.isAccessibilitySize ? nil : 2)
        let stamp = Text(MessageTimeline.label(time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        VStack(alignment:.leading,spacing:4) {
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.firstTextBaseline,spacing:6) {
                    nameLabel.fixedSize(horizontal:true,vertical:false)
                    Spacer(minLength:4)
                    stamp.fixedSize(horizontal:true,vertical:false)
                }
                VStack(alignment:.leading,spacing:3) { nameLabel; stamp }
            }
            if anchor {
                Label("原消息",systemImage:"scope").font(.caption.weight(.semibold)).foregroundStyle(UniColor.link)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading)
    }
}

struct MomentRow: View {
    let thread: ConversationView
    let message: MessageView
    var anchor = false
    var returned: (() -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @State private var route: CampusDestination?

    var body: some View {
        let mine = message.senderId == auth.profile?.id
        HStack(alignment:.top,spacing:10) {
            UniAvatar(url:mine ? auth.profile?.avatarUrl : thread.peer.avatarUrl,
                      name:mine ? "我" : thread.peer.nickname,size:31,shape:.circle).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:7) {
                ChatMomentHeading(name:mine ? "我" : thread.peer.nickname,time:message.createdAt,anchor:anchor)
                if let source = message.inlineInquiry {
                    SourceButton(source:source,route:$route)
                }
                if message.attachment != nil {
                    DirectFileCard(message:message)
                    if !message.content.isEmpty { Text(verbatim:message.content).font(.body).textSelection(.enabled) }
                } else if let card = CampusCard(message:message.content,space:CardEnvironment.space) {
                    CampusMessageCard(card:card,route:$route)
                } else {
                    Text(verbatim:message.content).font(.body).textSelection(.enabled)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .fullScreenCover(item:$route,onDismiss:returned) { $0.destination.environment(auth) }
    }
}

struct ChatMoment: View {
    let thread: ConversationView
    let anchorId: Int64
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    var quote: ((MessageView) -> Void)? = nil
    var enter: (() -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @State private var context: [MessageView] = []
    @State private var error: String?
    @State private var position: Int64?
    @State private var openId: Int64?
    @State private var request = UUID()
    @State private var removed = Set<Int64>()
    @State private var closed = false
    private var viewer: TeamViewer { TeamViewer(auth) }

    var body: some View {
        Group {
            if phase != .active { Color(uiColor:.systemBackground) }
            else if closed { UniFeedback("消息已不可用",systemImage:"lock") }
            else if let error { UniErrorState(error) { Task { await load() } } }
            else if context.isEmpty { UniBusy() }
            else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:6) {
                            ForEach(context) { item in
                                row(item,proxy:proxy)
                            }
                        }.padding(8).scrollTargetLayout()
                    }
                    .scrollPosition(id:$position,anchor:.center)
                    .toolbar {
                        UniTopItem(placement:.topBarTrailing) {
                            Button("定位原消息",systemImage:"scope") { locate(anchorId,proxy:proxy) }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge:.bottom) {
            if phase == .active, let target = context.first(where:{ $0.id == anchorId }) {
                if target.acceptsReply, let quote {
                    Button { quote(target) } label: {
                        Label("引用回复",systemImage:"arrowshape.turn.up.left.fill")
                            .frame(maxWidth:.infinity).frame(minHeight:36)
                    }.buttonStyle(UniAction(primary:true)).padding(.horizontal,16).padding(.vertical,8).background(UniColor.surface)
                } else if let enter {
                    Button("进入私信",action:enter).buttonStyle(UniAction(primary:true))
                        .padding(.vertical,9).frame(maxWidth:.infinity).background(UniColor.surface)
                }
            }
        }
        .uniNavigationDestination(item:$openId) { value in
            ChatMoment(thread:thread,anchorId:value,quote:quote,enter:enter)
        }
        .navigationTitle("前后消息")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of:viewer) { _,_ in close() }
        .onCampusBlock(auth) { event in
            if event.blocked, event.uid == thread.peer.uid { close() }
        }
        .onChange(of:phase) { _,next in
            if next != .active { request = UUID(); context = []; error = nil }
            if next == .background { openId = nil; position = nil }
            if next == .active { Task { await load() } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { note in
            guard let event = note.object as? FileWithdrawal, event.conversation == thread.id else { return }
            removed.insert(event.message)
            if let index = context.firstIndex(where:{ $0.id == event.message }) {
                context[index] = context[index].recalled
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in
            Task { await load() }
        }
    }

    private func row(_ item: MessageView, proxy: ScrollViewProxy) -> some View {
        let hit = item.id == anchorId
        return VStack(alignment:.leading,spacing:7) {
            if let reply = item.replyToId {
                ChatReplyLine(peer:thread.peer.nickname,original:context.first { $0.id == reply }) {
                    if context.contains(where:{ $0.id == reply }) { locate(reply,proxy:proxy) }
                    else { openId = reply }
                }
            }
            MomentRow(thread:thread,message:item,anchor:hit,returned:{
                Task { await load(keepingPosition:true) }
            })
        }.padding(14)
            .background(hit ? UniColor.blue.opacity(0.09) : Color.clear,in:RoundedRectangle(cornerRadius:14,style:.continuous))
            .id(item.id)
    }

    private func locate(_ id: Int64, proxy: ScrollViewProxy) {
        withAnimation(still ? nil : UniMotion.change) {
            proxy.scrollTo(id,anchor:.center)
        }
    }

    private func close() {
        closed = true
        request = UUID()
        context = []
        position = nil
        openId = nil
        removed = []
    }

    private func load(keepingPosition: Bool = false) async {
        guard !closed, phase == .active, auth.isAuthenticated, !Task.isCancelled else { return }
        let owner = viewer, key = UUID()
        let previous = keepingPosition ? position : nil
        request = key
        context = []
        error = nil
        do {
            let result = try await APIClient.shared.chatContext(thread.id, around: anchorId)
            guard request == key, owner == viewer, phase == .active, !Task.isCancelled else { return }
            guard result.allSatisfy({ $0.belongs(to:thread,viewer:owner.user) }) else {
                error = "消息已不可用"
                return
            }
            context = result.map { removed.contains($0.id) ? $0.recalled : $0 }
            position = previous.flatMap { id in result.contains(where:{ $0.id == id }) ? id : nil } ?? anchorId
        } catch {
            if request == key && owner == viewer && !Task.isCancelled {
                if GroupTimeline.denied(error) { close() }
                else { self.error = error.localizedDescription }
            }
        }
    }
}
