import SwiftUI
import UniPOCore
import UniPOUI

@MainActor @Observable final class RoomAction {
    var issue: String?
    private(set) var busy = false
    private(set) var completed = 0

    func run(_ auth: AuthStore, change: Bool = true,
             complete: @escaping @MainActor () -> Void = {},
             _ write: @escaping @MainActor () async throws -> Void) {
        guard !busy, auth.isAuthenticated else { return }
        busy = true
        issue = nil
        let viewer = TeamViewer(auth)
        Task { @MainActor in
            defer { busy = false }
            guard TeamViewer(auth) == viewer else { return }
            do {
                try await write()
                guard viewer == TeamViewer(auth) else { return }
                completed += 1
                complete()
                if change { campusRoomChanged() }
            } catch {
                if TeamViewer(auth) == viewer {
                    issue = error.localizedDescription
                    if GroupTimeline.denied(error) { campusRoomChanged() }
                }
            }
        }
    }
}

extension View {
    @MainActor func roomStatus(_ action: RoomAction) -> some View {
        self.disabled(action.busy)
            .overlay { if action.busy { UniBusy().padding(18).background(UniColor.surface,in:Circle()) } }
            .sensoryFeedback(.success,trigger:action.completed)
            .uniAlert("群聊",isPresented:Binding(get:{ action.issue != nil },set:{ if !$0 { action.issue = nil } })) {
                Button("好",role:.cancel) {}
            } message: { Text(action.issue ?? "") }
    }
}

private enum RoomDecision: String, Identifiable {
    case leave = "LEAVE", close = "CLOSE", cancel = "CANCEL_TRANSFER", accept = "TAKE", decline = "PASS"
    var id: Self { self }
    var title: String {
        switch self {
        case .leave: return "退出群聊"
        case .close: return "解散群聊"
        case .cancel: return "取消交接"
        case .accept: return "接任群主"
        case .decline: return "谢绝交接"
        }
    }
    var note: String {
        switch self {
        case .leave: return "退出后将无法访问群消息和文件。重新加入时只会看到新消息。"
        case .close: return "全体成员都将失去群聊、文件和公告的访问权限，这项操作无法撤销。"
        case .cancel: return "接任邀请将失效。"
        case .accept: return "你将负责成员审核、公告与群秩序，原群主将成为普通成员。"
        case .decline: return "现任群主将保留管理权。"
        }
    }
}

struct CampusRoomInfo: View {
    let timeline: GroupTimeline
    let reply: (RoomLine) -> Void
    let exit: () -> Void
    @Environment(AuthStore.self) private var auth
    @State private var editing = false
    @State private var preferences = false
    @State private var action = RoomAction()
    @State private var decision: RoomDecision?
    @State private var search: RoomFindMode?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Group {
            if let info = timeline.detail, info.joined, let member = info.me {
                content(info,member:member)
            } else { UniFeedback("群聊已不可用",systemImage:"lock") }
        }
        .navigationTitle("群资料").navigationBarTitleDisplayMode(.inline)
        .refreshable { await timeline.load() }
        .uniNavigationDestination(item:$search) { mode in RoomFinder(timeline:timeline,initial:mode,reply:reply) }
        .fullScreenCover(isPresented:$editing) {
            if let info = timeline.detail, info.canOpenProfileEditor(viewer: auth.profile?.id) {
                NavigationStack { CampusRoomEditor(detail:info) { _ in editing = false } }.environment(auth)
            } else {
                CampusPageUnavailable("当前无法修改群资料")
            }
        }
        .fullScreenCover(isPresented:$preferences) {
            if let info = timeline.detail, info.joined {
                NavigationStack { RoomPreferences(detail:info) }.environment(auth)
            } else { CampusPageUnavailable("已无法访问这个群聊") }
        }
        .roomStatus(action)
    }

    private func content(_ info: RoomDetail, member: RoomPerson) -> some View {
        let room = info.room
        return UniDirectory(.management) {
            Section {
                heading(room)
                    .listRowSeparator(.hidden,edges:.bottom)
                shortcuts
                UniNavigationLink { RoomPeople(timeline:timeline) } label: {
                    HStack(spacing:12) {
                        groupSymbol("person.2")
                        Text("群成员")
                        Spacer(minLength:0)
                        Text("\(room.memberCount) 人").font(.subheadline.monospacedDigit())
                            .foregroundStyle(UniColor.secondary)
                    }
                }.accessibilityIdentifier("group.info.members")
                UniNavigationLink { RoomAnnouncement(timeline:timeline) } label: {
                    announcement(info.notice)
                }.accessibilityIdentifier("group.info.notice")
            }
            Section("我的设置") {
                Button { preferences = true } label: {
                    HStack(spacing:8) {
                        LabeledContent("群昵称",value:member.name)
                        Image(systemName:"chevron.forward").font(.footnote.weight(.medium))
                            .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
                    }.foregroundStyle(UniColor.ink,UniColor.secondary).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.99))
                .accessibilityIdentifier("group.info.preferences")
                Toggle("置顶会话",isOn:Binding(get:{ room.favorite },set:{ set(info,pin:$0) }))
                Toggle("消息免打扰",isOn:Binding(get:{ room.quiet },set:{ set(info,quiet:$0) }))
            }
            if info.transferOffered {
                Section {
                    Button("接任群主") { decision = .accept }
                    Button("谢绝交接",role:.destructive) { decision = .decline }
                } header: { Text("群主邀请你接管这个群") }
            }
            if info.canManage { management(info) }
            Section {
                let end: RoomDecision = room.role == .owner ? .close : .leave
                Button(end.title,role:.destructive) { decision = end }
            } footer: {
                if room.role == .owner { Text("想退出但保留这个群？请先在成员列表中选择接任人，等对方接受后再退出。") }
            }
        }
        .toolbar {
            if let link = room.shareLink {
                UniTopItem(placement:.primaryAction) { CardTrigger(link:link,title:room.title,detail:room.about ?? "") }
            }
        }
        .uniConfirmationDialog(decision?.title ?? "群管理",
                            isPresented:Binding(get:{ decision != nil },set:{ if !$0 { decision = nil } }),
                            titleVisibility:.visible,presenting:decision) { op in
            Button(op.title,role:op == .accept ? nil : .destructive) {
                action.run(auth,complete:{
                    if op == .leave || op == .close { exit() }
                }) {
                    try await APIClient.shared.groupMembership(room,action:op.rawValue)
                }
            }
        } message: { item in Text(item.note) }
    }

    private func heading(_ room: CampusRoom) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
            : AnyLayout(HStackLayout(spacing:15))
        return VStack(alignment:.leading,spacing:13) {
            layout {
                RoomIcon(theme:room.theme,size:62,avatarURL:room.avatarUrl).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:6) {
                    Text(verbatim:room.title).font(.title3.weight(.semibold))
                        .foregroundStyle(UniColor.ink).accessibilityAddTraits(.isHeader)
                    Text("群号 \(String(room.id)) · \(room.discoverable ? "申请加入" : "仅限邀请")")
                        .font(.subheadline).foregroundStyle(UniColor.secondary).textSelection(.enabled)
                }
            }
            if let about = room.about, !about.isEmpty {
                Text(verbatim:about).font(.callout).foregroundStyle(UniColor.inkSoft)
                    .lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }
        }
        .padding(.top,6).frame(maxWidth:.infinity,alignment:.leading)
    }

    private var shortcuts: some View {
        let count = type.isAccessibilitySize ? 1 : (type >= .xxLarge ? 2 : 4)
        return LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:count),spacing:8) {
            shortcut(.all,"查找记录","magnifyingglass","search",label:"查找聊天记录")
            shortcut(.files,"群文件","folder","files",label:"群文件与照片")
            shortcut(.photos,"群照片","photo.on.rectangle","photos")
            shortcut(.polls,"群投票","chart.bar","polls")
        }
    }

    private func shortcut(_ mode: RoomFindMode, _ title: String, _ symbol: String,
                          _ name: String, label: String? = nil) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(HStackLayout(spacing:12))
            : AnyLayout(VStackLayout(spacing:8))
        return Button { search = mode } label: {
            layout {
                groupSymbol(symbol)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
            }
            .frame(maxWidth:.infinity,minHeight:type.isAccessibilitySize ? 44 : 64,
                   alignment:type.isAccessibilitySize ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton())
        .accessibilityLabel(label ?? title)
        .accessibilityIdentifier("group.info." + name)
    }

    private func groupSymbol(_ symbol: String) -> some View {
        Image(systemName:symbol).font(.system(size:21,weight:.medium))
            .foregroundStyle(UniColor.link).frame(width:27,height:25).accessibilityHidden(true)
    }

    private func announcement(_ notice: RoomNotice?) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:5))
            : AnyLayout(HStackLayout(spacing:10))
        return HStack(alignment:.top,spacing:12) {
            groupSymbol("megaphone")
            VStack(alignment:.leading,spacing:7) {
                layout {
                    Text("群公告").foregroundStyle(UniColor.ink)
                    if let notice {
                        if type < .xxLarge { Spacer(minLength:0) }
                        Label(notice.acknowledged ? "已确认" : "待确认",
                              systemImage:notice.acknowledged ? "checkmark.circle" : "circle.dotted")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(notice.acknowledged ? UniColor.secondary : UniColor.link)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                if let notice {
                    Text(verbatim:notice.content).font(.subheadline).foregroundStyle(UniColor.inkSoft)
                        .lineSpacing(3).lineLimit(type.isAccessibilitySize ? nil : 2)
                    Text(notice.author + " · " + MessageTimeline.label(notice.publishedAt))
                        .font(.caption).foregroundStyle(UniColor.secondary)
                }
            }
        }
        .padding(.vertical,4)
    }

    @ViewBuilder private func management(_ info: RoomDetail) -> some View {
        Section(info.room.role.label + "工作台") {
            if info.room.role == .owner {
                Button { editing = true } label: { Label("群资料与发言权限",systemImage:"gearshape") }
                if let next = info.successor {
                    Button { decision = .cancel } label: { LabeledContent("取消交接",value:"等待 " + next + " 确认") }
                }
            }
            UniNavigationLink { RoomInvite(timeline:timeline) } label: { Label("邀请同学",systemImage:"person.badge.plus") }
            UniNavigationLink { RoomPeople(timeline:timeline,initial:.invited) } label: { Label("发出的邀请",systemImage:"paperplane") }
            if info.room.discoverable {
                UniNavigationLink { RoomPeople(timeline:timeline,initial:.requests) } label: {
                    Label("入群申请",systemImage:"tray.and.arrow.down").badge(info.room.pendingRequests)
                }
            }
            UniNavigationLink { RoomModeration(timeline:timeline) } label: {
                Label("群消息举报",systemImage:"checkmark.shield").badge(info.pendingReports)
            }
            UniNavigationLink { RoomPeople(timeline:timeline,initial:.removed) } label: { Label("移出记录",systemImage:"person.badge.minus") }
        }
    }

    private func set(_ info: RoomDetail, pin: Bool? = nil, quiet: Bool? = nil) {
        action.run(auth) {
            _ = try await APIClient.shared.groupSettings(info.room,alias:info.me?.alias ?? "",
                favorite:pin ?? info.room.favorite,quiet:quiet ?? info.room.quiet)
            await timeline.load()
        }
    }
}

private struct RoomPreferences: View {
    let detail: RoomDetail
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var action = RoomAction()
    var body: some View {
        UniEditor {
            Section { TextField("我的群昵称",text:$name) } footer: { Text("仅在本群显示。留空使用个人昵称。\(name.utf16.count)/24") }
        }
        .onAppear { name = detail.me?.alias ?? "" }
        .navigationTitle("我的群昵称").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
            UniTopItem(placement:.confirmationAction) {
                Button("保存") {
                    let room = detail.room
                    action.run(auth,complete:{ dismiss() }) {
                        _ = try await APIClient.shared.groupSettings(room,alias:name,favorite:room.favorite,quiet:room.quiet)
                    }
                }.disabled(name.utf16.count > 24)
            }
        }
        .roomStatus(action)

    }
}
