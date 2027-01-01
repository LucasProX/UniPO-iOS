import SwiftUI
import UniPOCore
import UniPOUI

/// Looking around a quote must not advance a read receipt or change the conversation's scroll position.
struct RoomWindowView: View {
    let group: Int64
    let message: Int64
    var reply: ((RoomLine) -> Void)? = nil
    var enter: (() -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var size
    @State private var window: RoomWindow?
    @State private var issue: String?
    @State private var target: Int64?
    @State private var poll: Int64?
    @State private var file: RoomLine?
    @State private var card: CampusDestination?
    @State private var revision = UUID()
    @State private var active = false
    @State private var closed = false
    private var viewer: TeamViewer { TeamViewer(auth) }
    private var focus: Int64 { target ?? message }

    var body: some View {
        Group {
            if phase != .active { Color(uiColor:.systemBackground) }
            else if closed { UniFeedback("请重新打开群聊",systemImage:"lock") }
            else if let issue { UniErrorState(issue) { Task { await load() } } }
            else if let window, window.focus == focus {
                transcript(window)
            } else { UniLoadingState("定位消息…") }
        }
        .background(UniColor.paper)
        .navigationTitle("消息上下文").navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(item:$poll) { RoomPollReader(group:group,message:$0) }
        .uniNavigationDestination(item:$file) { RoomFileViewer(group:group,message:$0.id) }
        .campusPage($card)
        .onAppear { active = true }
        .onDisappear { active = false }
        .task(id:focus) { window = nil; await load() }
        .onChange(of:viewer) { _,_ in
            closed = true
            clear()
        }
        .onChange(of:phase) { _,next in
            if next == .active { Task { await load() } }
            else if next == .background { clear() }
            else { revision = UUID(); window = nil; issue = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if active && phase == .active { Task { await load() } }
        }
    }

    private func transcript(_ value: RoomWindow) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing:13) {
                    if let earlier = value.before {
                        Button("查看更早的消息") { target = earlier }.frame(minHeight:44)
                    }
                    ForEach(value.items) { entry in
                        line(entry).id(entry.id)
                    }
                    if let later = value.after {
                        Button("查看之后的消息") { target = later }.frame(minHeight:44)
                    }
                }.padding(.vertical,16)
            }
            .task(id:value.focus) {
                await Task.yield()
                reader.scrollTo(value.focus,anchor:.center)
            }
            .toolbar {
                UniTopItem(placement:.primaryAction) {
                    Button("定位原消息",systemImage:"scope") {
                        if focus != message { target = message }
                        else {
                            withAnimation(reduce ? nil : UniMotion.change) {
                                reader.scrollTo(message,anchor:.center)
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                if let row = value.original, let reply {
                    Button { reply(row) } label: {
                        Label("引用回复",systemImage:"arrowshape.turn.up.left")
                            .font(.headline).frame(maxWidth:.infinity,minHeight:46)
                    }.buttonStyle(UniAction(primary:true)).buttonBorderShape(.roundedRectangle(radius:14)).tint(UniColor.actionFill)
                        .padding(.horizontal,16).padding(.vertical,9).background(UniColor.surface)
                } else if let enter {
                    Button("进入群聊",action:enter).buttonStyle(UniAction(primary:true)).tint(UniColor.actionFill)
                        .padding(.vertical,9).frame(maxWidth:.infinity).background(UniColor.surface)
                }
            }
        }.refreshable { await load() }
    }

    private func line(_ entry: RoomLine) -> some View {
        VStack(alignment:entry.mine ? .trailing : .leading,spacing:6) {
            if entry.id == focus {
                Label(focus == message ? "原消息" : "已定位",systemImage:"scope")
                    .font(.caption.weight(.semibold)).foregroundStyle(UniColor.link)
                    .frame(maxWidth:.infinity)
            }
            if entry.withdrawn {
                Text("消息已撤回").font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity)
            } else {
                HStack(spacing:7) {
                    if entry.mine { Spacer(minLength:0) }
                    UniAvatar(url:entry.author.avatarUrl,name:entry.author.nickname,size:23,shape:.circle)
                    RoomAuthorName(author:entry.author)
                    if !size.isAccessibilitySize {
                        Text(MessageTimeline.label(entry.sentAt)).font(.caption2).foregroundStyle(UniColor.tertiary).fixedSize()
                    }
                    if !entry.mine { Spacer(minLength:0) }
                }
                if size.isAccessibilitySize {
                    Text(MessageTimeline.label(entry.sentAt)).font(.caption2).foregroundStyle(UniColor.tertiary)
                }
                RoomLineContent(line:entry,handle:handle)
                    .frame(maxWidth:.infinity,alignment:entry.mine ? .trailing : .leading)
                    .padding(entry.mine ? .leading : .trailing,size.isAccessibilitySize ? 0 : 42)
            }
        }
        .padding(.horizontal,16).padding(.vertical,entry.id == focus ? 13 : 2)
        .background(entry.id == focus ? UniColor.link.opacity(0.06) : Color.clear)
    }
    private func handle(_ action: RoomIntent) {
        switch action {
        case .view(let key): target = key
        case .attachment(let row): file = row
        case .poll(let id): poll = id
        case .card(let route): card = route
        default: break
        }
    }

    private func clear() {
        revision = UUID()
        window = nil
        file = nil
        poll = nil
        card = nil
        issue = nil
    }

    private func load() async {
        guard !closed, phase == .active, auth.isAuthenticated, !Task.isCancelled else { return }
        let run = UUID(), owner = viewer
        let key = focus
        revision = run
        issue = nil
        do {
            let value = try await APIClient.shared.roomWindow(group,message:key)
            guard !Task.isCancelled, revision == run, owner == viewer,
                  key == focus, phase == .active else { return }
            guard value.focus == key, value.items.allSatisfy({ $0.groupId == group }) else {
                throw URLError(.cannotParseResponse)
            }
            window = value
        } catch {
            guard !Task.isCancelled, revision == run, owner == viewer else { return }
            clear()
            if GroupTimeline.denied(error) { closed = true }
            else { issue = error.localizedDescription }
        }
    }
}
