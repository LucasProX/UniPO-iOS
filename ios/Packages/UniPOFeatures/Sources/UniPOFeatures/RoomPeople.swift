import SwiftUI
import UniPOCore
import UniPOUI

enum RoomRoster: String {
    case active, requests, invited, removed, seen, unseen
    var title: String {
        switch self {
        case .active: return "群成员"
        case .requests: return "入群申请"
        case .invited: return "发出的邀请"
        case .removed: return "移出记录"
        case .seen: return "已确认公告"
        case .unseen: return "未确认公告"
        }
    }
    var empty: String {
        switch self {
        case .active: return "没有找到成员"
        case .requests: return "暂无待审核申请"
        case .invited: return "没有等待确认的邀请"
        case .removed: return "暂无移出记录"
        case .seen: return "暂时还没人确认"
        case .unseen: return "全员已确认"
        }
    }
}

private struct SeatChange: Identifiable {
    let op: String
    let label: String
    let person: RoomPerson
    var minutes: Int? = nil
    var id: String { op + person.uid }
    var explanation: String {
        switch op {
        case "APPROVE": return "同意后，对方只能查看加入后的群消息。"
        case "PROMOTE": return "管理员可以发公告、管理群成员和处理群内举报。"
        case "DEMOTE": return "对方将回到普通成员身份，发出但未被接受的邀请会失效。"
        case "TRANSFER": return "对方确认后，你会成为普通成员，你发出的待确认邀请也会失效。"
        case "REMOVE": return "对方将无法查看本群内容。群主解除限制后才可以再次申请。"
        case "UNBAN": return "解除限制后，本人仍需重新申请或接受邀请。"
        default: return "确认对「" + person.nickname + "」执行此操作？"
        }
    }
    var destructive: Bool { ["REMOVE","REJECT","RETRACT","DEMOTE"].contains(op) }
}

struct RoomPeople: View {
    let timeline: GroupTimeline
    var initial: RoomRoster = .active
    var select: ((RoomPerson) -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var type
    @State private var list = CommunityList<RoomPerson>()
    @State private var visibilityRevision = UUID()
    @State private var query = ""
    @State private var decision: SeatChange?
    @State private var action = RoomAction()
    @State private var dialog: ConversationView?
    @State private var visible = false
    @State private var reviewed: String?
    @State private var loadedQuery: String?
    private var allowed: Bool {
        guard auth.isAuthenticated, let detail = timeline.detail, detail.joined,
              detail.me?.id == auth.profile?.id else { return false }
        if [.seen,.unseen].contains(initial), detail.notice == nil { return false }
        if initial == .requests { return detail.canOpenApplications(viewer: auth.profile?.id) }
        return initial == .active || detail.canManage
    }
    private var owner: String {
        let viewer = TeamViewer(auth)
        return "\(viewer.revision):\(viewer.user ?? 0):\(viewer.school ?? 0):\(timeline.seatEpoch):\(timeline.detail?.room.role.rawValue ?? ""):\(allowed)"
    }
    private var request: String { "\(owner):\(initial.rawValue):\(query)" }

    private var roster: some View {
        Group {
            if let info = timeline.detail, allowed {
                UniDirectory {
                    if select == nil, initial == .active, query.isEmpty {
                        HStack(spacing:8) {
                            Text("全部成员").font(.subheadline.weight(.medium))
                            Text("\(info.room.memberCount)").font(.subheadline.monospacedDigit())
                        }
                        .foregroundStyle(UniColor.secondary)
                        .accessibilityElement(children:.combine).accessibilityAddTraits(.isHeader)
                        .listRowSeparator(.hidden)
                    }
                    if initial == .requests {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(info.room.title).font(.headline)
                            Text(reviewed ?? "同意后，对方可查看加入后发送的群消息。")
                                .font(.footnote).foregroundStyle(reviewed == nil ? Color.secondary : UniColor.link)
                        }.padding(.vertical,4)
                    }
                    if initial == .removed {
                        Text("移出后，只有群主可以解除限制。").font(.footnote).foregroundStyle(.secondary)
                    }
                    if loadedQuery == request {
                        ForEach(list.rows.filter { select == nil || $0.id != info.me?.id }) { member in
                            if initial == .requests {
                                application(info, member:member)
                            } else {
                                memberRow(info,member:member)
                            }
                        }
                    }
                    RoomListTail(list:list,empty:query.isEmpty ? initial.empty : "没有匹配的同学") { await load(more:$0) }
                }
                .uniSearchBar(text: $query, prompt: "查找昵称或 UID")
            } else { UniFeedback("名单不可用",systemImage:"lock") }
        }
    }

    private func memberRow(_ info: RoomDetail, member: RoomPerson) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:6))
                                             : AnyLayout(HStackLayout(spacing:12))
        return layout {
            if let select {
                Button { select(member) } label: { identity(member) }
                    .buttonStyle(TactileButton(scale:0.985))
                    .accessibilityIdentifier("group.member.\(member.id)")
                    .disabled(!member.role.active || !StudentPlate.visibleUID(member.uid))
            } else {
                profile(member)
                if StudentPlate.visibleUID(member.uid) { controls(info,person:member) }
            }
        }.padding(.vertical,4)
    }

    private var confirmingDecision: Binding<Bool> {
        Binding<Bool>(
            get: { self.decision != nil },
            set: { presented in
                if !presented { self.decision = nil }
            }
        )
    }

    private var decisionTitle: String {
        guard let decision else { return "管理 · " }
        return "\(decision.label) · \(decision.person.name)"
    }

    var body: some View {
        roster
        .navigationTitle(select == nil ? initial.title : "提醒谁").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id:request) {
            guard !Task.isCancelled else { return }
            let changed = loadedQuery != request
            loadedQuery = request
            if changed { list.clear() }
            guard allowed else { return }
            if changed && !query.isEmpty { do { try await Task.sleep(for:.milliseconds(300)) } catch { return } }
            await load(keepingPages:!changed)
        }
        .onChange(of:owner) { _,_ in decision = nil; dialog = nil; reviewed = nil }
        .onCampusBlock(auth) { _ in
            // Invalidate the request as well as its rows. An old page or a late
            // private-chat response must not restore someone just blocked.
            visibilityRevision = UUID()
            decision = nil; dialog = nil; reviewed = nil
            list.clear(preservingWindow:true)
            if allowed { Task { await load(keepingPages:true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if visible && allowed && decision == nil && !action.busy && !list.loading {
                Task { await load(keepingPages:true) }
            }
        }
        .fullScreenCover(item:$dialog) { MessagesView(initialConversation:$0).environment(auth) }
        .uniConfirmationDialog(decisionTitle, isPresented: confirmingDecision,
                            titleVisibility: .visible, presenting: decision) { item in
            Button(item.label, role: item.destructive ? .destructive : nil) { confirm(item) }
        } message: { item in Text(item.explanation) }
        .roomStatus(action)
    }

    private func confirm(_ item: SeatChange) {
        let seat = timeline.seatEpoch
        let visibility = visibilityRevision
        action.run(auth, complete: {
            guard seat == timeline.seatEpoch, visibility == visibilityRevision, allowed else { return }
            if initial == .requests {
                list.remove(item.person.id)
                let outcome = item.op == "APPROVE" ? "已同意" : "已拒绝"
                reviewed = "\(outcome)「\(item.person.nickname)」的申请"
            }
            Task { await load(keepingPages: true) }
        }) {
            guard seat == timeline.seatEpoch, visibility == visibilityRevision, allowed, list.rows.contains(item.person) else {
                throw ToolIssue("成员信息已变化，请刷新后再操作")
            }
            if initial == .requests {
                guard timeline.detail?.canReviewApplication(item.person, viewer: auth.profile?.id) == true else {
                    throw ToolIssue("这份申请已无法审核，请刷新名单")
                }
            }
            try await APIClient.shared.groupManage(timeline.id, person: item.person,
                                                   decision: item.op, minutes: item.minutes)
        }
    }

    private func profile(_ member: RoomPerson) -> some View {
        UserProfileLink(uid:member.uid,name:member.name) { identity(member) }
            .disabled(!StudentPlate.visibleUID(member.uid))
            .accessibilityValue(spokenIdentity(member))
            .accessibilityIdentifier("group.member.\(member.id)")
    }

    private func spokenIdentity(_ member: RoomPerson) -> String {
        guard StudentPlate.visibleUID(member.uid), member.role.active else { return "" }
        var parts = [String]()
        if member.name != member.nickname { parts.append("昵称" + member.nickname) }
        if member.role.staff { parts.append(member.role.label) }
        if let card = member.card, card.uid == member.uid {
            if let pin = card.visiblePin { parts.append(pin.title + "签到徽章") }
            if let level = card.visibleLevel { parts.append("等级 \(level)") }
        }
        return parts.joined(separator:"，")
    }

    private func identity(_ member: RoomPerson) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                     : AnyLayout(HStackLayout(spacing:5))
        return HStack(alignment:.center,spacing:13) {
            UniAvatar(url:member.avatarUrl,name:member.nickname,size:48,shape:.circle)
            VStack(alignment:.leading,spacing:5) {
                layout {
                    Text(verbatim:member.name).font(.body.weight(.semibold))
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                    if member.role.active && StudentPlate.visibleUID(member.uid) {
                        HStack(spacing:5) {
                            if member.role.staff {
                                Text(member.role.label).font(.caption2.weight(.semibold)).foregroundStyle(UniColor.link)
                                    .padding(.horizontal,6).padding(.vertical,3)
                                    .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:5))
                            }
                            // An absent seat card must not fall back to a surrounding feed's nameplate.
                            if let card = member.card, card.uid == member.uid {
                                StudentMarks(uid:member.uid,direct:card,level:true)
                            }
                        }.layoutPriority(1)
                    }
                }
                Text(verbatim:identityDetail(member))
                    .lineLimit(type.isAccessibilitySize ? nil : 2).font(.footnote).foregroundStyle(UniColor.secondary)
                if member.muted { Text("禁言中").font(.caption).foregroundStyle(UniColor.secondary) }
                if initial != .requests, let note = member.note, !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength:0)
        }.foregroundStyle(UniColor.ink).contentShape(Rectangle())
    }

    private func identityDetail(_ member: RoomPerson) -> String {
        var details = [String]()
        if member.id == auth.profile?.id { details.append("我") }
        if member.name != member.nickname { details.append(member.nickname) }
        if StudentPlate.visibleUID(member.uid) { details.append("UID " + member.uid) }
        return details.joined(separator:" · ")
    }

    private func application(_ info: RoomDetail, member: RoomPerson) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            profile(member)
            if let note = member.note, !note.isEmpty {
                Text(note).font(.body).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(12).background(UniColor.paper,in:RoundedRectangle(cornerRadius:12))
            } else {
                Text("对方没有附言").font(.subheadline).foregroundStyle(.secondary)
            }
            if info.canReviewApplication(member, viewer:auth.profile?.id) {
                HStack(spacing: 10) {
                    Button(role:.destructive) { choose("REJECT","拒绝申请",member) } label: {
                        Text("拒绝").frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(.borderless)
                    .accessibilityLabel("拒绝\(member.nickname)的申请")
                    Button { choose("APPROVE","同意入群",member) } label: {
                        Text("同意入群").fontWeight(.medium)
                            .frame(maxWidth:.infinity,minHeight:44)
                            .foregroundStyle(.white).background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:14))
                    }.buttonStyle(TactileButton())
                    .accessibilityLabel("同意\(member.nickname)入群")
                }.font(.subheadline)
            }
        }.padding(.vertical, 10)
    }

    @ViewBuilder private func controls(_ info: RoomDetail, person: RoomPerson) -> some View {
        let me = person.id == info.me?.id
        let owner = info.room.role == .owner
        let manage = info.room.role.mayManage(person.role,sameUser:me)
        if initial == .invited && person.canRetract == true {
            Button("撤销") { choose("RETRACT","撤销邀请",person) }.buttonStyle(.borderless)
        } else if initial == .removed && owner {
            Button("解除限制") { choose("UNBAN","解除限制",person) }.buttonStyle(.borderless)
        } else if !me && person.role.active {
            UniMenu {
                UniMenuOption("私信",systemImage:"bubble.left") {
                    let revision = auth.authenticationRevision
                    let seat = timeline.seatEpoch, visibility = visibilityRevision
                    action.run(auth,change:false) {
                        let target = try await APIClient.shared.createConversation(peerUid:person.uid,source:.group(timeline.id))
                        guard revision == auth.authenticationRevision, seat == timeline.seatEpoch,
                              visibility == visibilityRevision, target.peer.uid == person.uid, allowed,
                              list.rows.contains(where:{ $0.id == person.id && $0.uid == person.uid && $0.role.active })
                        else { return }
                        dialog = target
                    }
                }
                if manage && initial == .active {
                    if owner {
                        if person.role == .admin { UniMenuOption("取消管理员") { choose("DEMOTE","取消管理员",person) } }
                        else { UniMenuOption("设为管理员") { choose("PROMOTE","设为管理员",person) } }
                        if info.successor == nil { UniMenuOption("交接群主") { choose("TRANSFER","邀请接任群主",person) } }
                    }
                    if person.role == .member {
                        if person.muted { UniMenuOption("解除禁言") { choose("MUTE","解除禁言",person,0) } }
                        else {
                            UniMenuBranch("限时禁言") {
                                UniMenuOption("10 分钟") { choose("MUTE","禁言 10 分钟",person,10) }
                                UniMenuOption("1 小时") { choose("MUTE","禁言 1 小时",person,60) }
                                UniMenuOption("1 天") { choose("MUTE","禁言 1 天",person,1440) }
                                UniMenuOption("7 天") { choose("MUTE","禁言 7 天",person,10080) }
                            }
                        }
                    }
                    UniMenuOption("移出群聊",role:.destructive) { choose("REMOVE","移出群聊",person) }
                }
            } label: {
                Image(systemName:"ellipsis").font(.body.weight(.medium)).foregroundStyle(UniColor.secondary)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }
            .accessibilityLabel("与" + person.name + "互动")
        }
    }
    private func choose(_ op: String, _ name: String, _ member: RoomPerson, _ minutes: Int? = nil) {
        decision = .init(op:op,label:name,person:member,minutes:minutes)
    }

    private func load(more: Bool = false, keepingPages: Bool = false) async {
        guard allowed, !Task.isCancelled, !more || loadedQuery == request else { return }
        let text = query, scope = owner, visibility = visibilityRevision
        await list.reload(more:more, preservingWindow:keepingPages) { cursor in
            do {
                let value = try RoomPerson.rosterQuery(text)
                let result = try await APIClient.shared.roomMembers(timeline.id,mode:initial.rawValue,text:value,cursor:cursor)
                guard scope == owner, visibility == visibilityRevision, text == query, allowed, !Task.isCancelled else {
                    throw CancellationError()
                }
                return result
            } catch {
                if !Task.isCancelled, scope == owner, visibility == visibilityRevision,
                   text == query, GroupTimeline.denied(error) {
                    list.clear(); await timeline.load()
                }
                throw error
            }
        }
    }
}
