import SwiftUI
import UniPOCore
import UniPOUI

enum RoomDirectoryPage: String, CaseIterable, Identifiable {
    case mine, discover, invited, applied, create
    var id: String { rawValue }
    var name: String {
        switch self {
        case .mine: return "我的"
        case .discover: return "找群"
        case .invited: return "邀请"
        case .applied: return "申请中"
        case .create: return "创建"
        }
    }
    var empty: String {
        switch self {
        case .mine, .create: return "还没加入校园群"
        case .discover: return "暂无开放申请的校园群"
        case .invited: return "没有待确认的邀请"
        case .applied: return "没有审核中的申请"
        }
    }
}

struct RoomUnread: View {
    let count: Int
    var quiet = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.caption2.bold()).monospacedDigit()
                .foregroundStyle(quiet ? UniColor.surface : UniColor.actionInk)
                .lineLimit(1).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal,5).frame(minWidth:18,minHeight:18)
                .background(quiet ? UniColor.secondary : UniColor.actionFill, in: Capsule())
                .contentTransition(still ? .identity : .numericText(value: Double(count)))
                .animation(still ? nil : UniMotion.change, value: min(100, count))
                .accessibilityLabel("\(count) 条未读")
        }
    }
}

struct RoomIcon: View {
    let theme: RoomTheme
    var size: CGFloat = 48
    var avatarURL: String? = nil
    var body: some View {
        CampusPrivateThumbnail(path:avatarURL,pixels:360) {
            RoomPortrait(theme:theme)
        }
        .frame(width:size,height:size)
        .clipShape(Circle()).overlay { Circle().strokeBorder(.black.opacity(0.06),lineWidth:0.5) }
        .accessibilityHidden(true)
    }
}

/// The fallback is chosen by the group's selected subject. It contains no
/// member images, and a private upload still wins whenever it can be read.
private struct RoomPortrait: View {
    let theme: RoomTheme
    private var key: String {
        switch theme {
        case .camera: return "camera2"
        case .study: return "coding"
        case .sport: return "eastcourt"
        case .music: return "guitar"
        case .club: return "eventgallery"
        case .cat: return "calico"
        case .sky: return "lakewalk"
        case .wave: return "ocean"
        }
    }
    private var symbol: String {
        switch theme {
        case .camera: return "camera"
        case .study: return "book.closed"
        case .sport: return "basketball"
        case .music: return "music.note"
        case .club: return "person.2"
        case .cat: return "pawprint"
        case .sky: return "sun.max"
        case .wave: return "water.waves"
        }
    }
    private var icon: some View {
        UniColor.link.opacity(0.10).overlay {
            GeometryReader { box in
                Image(systemName:symbol).resizable().scaledToFit().foregroundStyle(UniColor.link)
                    .padding(min(box.size.width,box.size.height) * 0.255)
                    .frame(width:box.size.width,height:box.size.height)
            }
        }
    }
    var body: some View {
        #if DEBUG && UNIPO_PERSONAL
        if TrialEnvironment.shared.offline, let url = AppConfig.absoluteURL("sample:" + key) {
            RemoteImage(url:url) { state in
                if case .success(let image) = state { image.resizable().scaledToFill() }
                else { icon }
            }
        } else { icon }
        #else
        icon
        #endif
    }
}

struct ConversationSummary: View {
    let name: String
    let stamp: String
    let preview: String
    let unread: Int
    var notice = ""
    var roomAlert = ""
    var favorite = false
    var quiet = false
    var mentioned = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:5) {
                Text(name).uniFont(17, weight:.semibold)
                    .lineLimit(size.isAccessibilitySize ? 2 : 1).foregroundStyle(.primary)
                if !roomAlert.isEmpty, size < .xxLarge { roomStatus }
                if favorite {
                    Image(systemName:"pin.fill").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("已置顶")
                }
                if quiet {
                    Image(systemName:"bell.slash").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("免打扰")
                }
                Spacer(minLength:3)
                if !size.isAccessibilitySize { time }
            }
            if !roomAlert.isEmpty, size >= .xxLarge { roomStatus }
            if size.isAccessibilitySize {
                HStack(spacing:6) {
                    time
                    Spacer(minLength:0)
                    badge
                }
                if !notice.isEmpty { Text(notice).uniFont(14, weight:.medium).foregroundStyle(UniColor.link) }
                excerpt.lineLimit(2)
            } else {
                HStack(spacing:5) {
                    if !notice.isEmpty {
                        Text(notice).uniFont(14, weight:.medium).foregroundStyle(UniColor.link)
                            .lineLimit(1).layoutPriority(1)
                    }
                    excerpt.lineLimit(1)
                    Spacer(minLength:0)
                    badge
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth:.infinity,minHeight:46,alignment:.leading)
        .contentShape(Rectangle())
    }

    // The room can have a pending announcement or request while the last
    // message is unrelated. Keep that state with the room, not its preview.
    private var roomStatus: some View {
        Text(roomAlert).uniFont(11, weight: .medium)
            .foregroundStyle(UniColor.link)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(UniColor.link.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
    }

    private var excerpt: some View {
        Text(verbatim:preview).uniFont(14).foregroundStyle(UniColor.secondary)
    }
    private var time: some View {
        Text(stamp).uniFont(12).foregroundStyle(UniColor.tertiary).lineLimit(1).fixedSize()
    }
    private var badge: some View { RoomUnread(count:unread,quiet:quiet && !mentioned) }
}

struct RoomCell: View {
    let room: CampusRoom
    var directory = false
    private var summary: String {
        if directory || !room.role.active {
            let about = room.about?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            return "\(room.memberCount) 人 · " + (about.isEmpty ? "群号 \(room.id)" : about)
        }
        let raw = room.preview ?? ""
        if let card = CampusCard(message:raw,space:CardEnvironment.space) { return card.label + " · " + card.title }
        return raw.isEmpty ? "群聊 · \(room.memberCount) 人" : raw
    }
    var body: some View {
        HStack(alignment:.top,spacing:12) {
            RoomIcon(theme:room.theme,size:50,avatarURL:room.avatarUrl)
                .overlay(alignment:.bottomTrailing) {
                    if !directory {
                        Image(systemName:"person.2.fill").font(.system(size:9,weight:.semibold))
                            .foregroundStyle(Color.white).frame(width:19,height:19)
                            .background(UniColor.jadeFill,in:Circle())
                            .overlay { Circle().stroke(UniColor.surface,lineWidth:2) }
                            .accessibilityLabel("群聊")
                    }
                }
            ConversationSummary(name:room.title, stamp:directory ? room.role.label : RelativeTime.text(from:room.updatedAt),
                                preview:summary, unread:room.unread,
                                roomAlert:directory && room.hasPendingApplications && !room.mentioned ? "" : room.alertTitle,
                                favorite:room.favorite, quiet:room.quiet, mentioned:room.mentioned)
        }.padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
    }
}

struct RoomListTail<Row: Identifiable & Decodable>: View {
    let list: CommunityList<Row>
    let empty: String
    let fetch: (Bool) async -> Void
    var body: some View {
        if list.loading {
            HStack { Spacer(); UniBusy(); Spacer() }.listRowBackground(Color.clear)
        } else if let issue = list.error {
            Button { Task { await fetch(list.cursor != nil) } } label: {
                Label(issue + " · 重试",systemImage:"arrow.clockwise").font(.footnote)
            }
        } else if list.fetched && list.rows.isEmpty {
            UniFeedback(empty,systemImage:"tray").listRowBackground(Color.clear)
        } else if list.cursor != nil {
            Button("加载更多") { Task { await fetch(true) } }.font(.subheadline)
        }
    }
}

private enum RoomDirectoryTarget: Hashable {
    case thread(Int64)
    case applications(Int64)
}

struct CampusGroupDirectory: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var rows
    @State private var origin: ConversationOrigin?
    @State private var page: RoomDirectoryPage
    @State private var creating: Bool
    @State private var search = ""
    @State private var destination: RoomDirectoryTarget?
    @State private var justCreated: (id: Int64, viewer: TeamViewer)?
    @State private var list = CommunityList<CampusRoom>()
    @State private var active = false
    private var viewer: TeamViewer { TeamViewer(auth) }
    private var request: String {
        "\(viewer.revision):\(viewer.user ?? 0):\(viewer.school ?? 0):\(phase == .active):\(page.rawValue):\(search)"
    }

    init(initial: RoomDirectoryPage = .mine) {
        _page = State(initialValue:initial == .create ? .mine : initial)
        _creating = State(initialValue:initial == .create)
    }

    var body: some View {
        List {
            UniChoiceBar("群列表",selection:$page, values: RoomDirectoryPage.allCases.filter { $0 != .create }) { $0.name }.listRowSeparator(.hidden)
            if page == .discover {
                Text("本校 · 仅展示开放申请的群聊").font(.footnote).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
            if phase == .active {
                ForEach(list.rows) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            guard destination == nil else { return }
                            origin = .group(group.id)
                            destination = .thread(group.id)
                        } label: {
                            RoomCell(room:group,directory:true)
                        }.buttonStyle(TactileButton(scale:0.98))
                            .conversationSource(.group(group.id), in:rows, still:still)
                        if page == .mine && group.hasPendingApplications {
                            Button {
                                guard destination == nil else { return }
                                origin = nil
                                destination = .applications(group.id)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "person.badge.clock")
                                    Text("审核入群申请").fontWeight(.medium)
                                    Text("\(group.pendingRequests)").monospacedDigit()
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.forward").font(.caption)
                                }
                                .font(.subheadline).foregroundStyle(UniColor.link)
                                .frame(minHeight: 44).padding(.horizontal,12).contentShape(Rectangle())
                                .background(UniColor.link.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                            .accessibilityLabel("\(group.title)，审核 \(group.pendingRequests) 份入群申请")
                            .accessibilityIdentifier("room.review.\(group.id)")
                        }
                    }
                }
                RoomListTail(list:list,empty:search.isEmpty ? page.empty : "没有匹配的群") { await load(more:$0) }
            }
        }
        .listStyle(.plain)
        .uniSearchBar(text: $search, prompt: "输入群名或群号")
        .navigationTitle("校园群").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.primaryAction) {
                Button("创建群聊",systemImage:"person.2.badge.plus") { creating = true }
            }
        }
        .uniNavigationDestination(item:$destination) { target in
            switch target {
            case .thread(let id):
                CampusGroupChat(id:id).conversationEntrance(.group(id), from:origin, in:rows, still:still)
            case .applications(let id): RoomApplicationReview(id:id)
            }
        }
        .fullScreenCover(isPresented:$creating, onDismiss: openCreatedRoom) {
            NavigationStack {
                CampusRoomEditor { newRoom in
                    justCreated = (newRoom.id, viewer)
                    creating = false
                }
            }.environment(auth)
        }
        .onAppear { active = true }
        .onDisappear { active = false }
        .onChange(of:viewer) { _,_ in
            list.clear()
            justCreated = nil
            origin = nil
            creating = false
            destination = nil
            dismiss()
        }
        .onChange(of:destination) { prior, next in
            if prior != nil && next == nil && page == .mine { Task { await load(keepingPages:true) } }
        }
        .onChange(of:phase) { _,next in
            if next == .background { list.clear(); search = ""; justCreated = nil; origin = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if phase == .active && active && !creating && !list.loading { Task { await load(keepingPages:true) } }
        }
        .refreshable { await load() }
        .task(id:request) {
            guard phase == .active, !Task.isCancelled else { return }
            list.clear()
            if !search.isEmpty { do { try await Task.sleep(for:.milliseconds(340)) } catch { return } }
            await load()
        }
    }

    private func openCreatedRoom() {
        defer { justCreated = nil }
        guard let justCreated, viewer == justCreated.viewer, phase == .active,
              auth.isAuthenticated, destination == nil else { return }
        origin = nil
        page = .mine
        search = ""
        destination = .thread(justCreated.id)
    }

    private func load(more: Bool = false, keepingPages: Bool = false) async {
        guard !Task.isCancelled, auth.isAuthenticated, phase == .active else { return }
        let query = search.channelText, mode = page.rawValue, captured = request
        await list.reload(more:more,preservingWindow:keepingPages) { token in
            guard query.utf16.count <= 60 else { throw ToolIssue("关键词最多 60 字") }
            let response = try await APIClient.shared.campusGroups(mode:mode,text:query,cursor:token)
            guard !Task.isCancelled, captured == request, phase == .active else { throw CancellationError() }
            return response
        }
    }
}

private struct RoomApplicationReview: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var timeline: GroupTimeline
    private var owner: TeamViewer { TeamViewer(auth) }

    @MainActor init(id: Int64) { _timeline = State(initialValue: GroupTimeline.forReview(id)) }

    private var canOpenApplications: Bool {
        guard phase != .background, auth.isAuthenticated, let detail = timeline.detail else { return false }
        return detail.canOpenApplications(viewer: owner.user)
    }

    var body: some View {
        Group {
            if let issue = timeline.issue {
                UniErrorState(issue) { Task { await refresh() } }
            } else if timeline.detail == nil {
                UniLoadingState("正在确认群管理权限…")
            } else if canOpenApplications {
                RoomPeople(timeline: timeline, initial: .requests).id(timeline.seatEpoch)
            } else {
                UniFeedback("当前无法审核入群申请", systemImage:"lock")
            }
        }
        .navigationTitle("入群申请").navigationBarTitleDisplayMode(.inline)
        .task(id:owner) { timeline.reset(); await refresh() }
        .onChange(of:phase) { _, next in
            if next == .background { timeline.reset() }
            else if next == .active && timeline.detail == nil { Task { await refresh() } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        guard phase == .active, let account = owner.user, !Task.isCancelled else { return }
        await timeline.load(as:account)
    }
}
