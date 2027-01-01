import SwiftUI
import UniPOCore
import UniPOUI

struct RoomInvite: View {
    let timeline: GroupTimeline
    @Environment(AuthStore.self) private var auth
    @State private var query = ""
    @State private var list = CommunityList<RoomCandidate>()
    @State private var selected: RoomCandidate?
    @State private var action = RoomAction()
    private var term: String { query.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var valid: Bool { term.isEmpty || (term.count >= 2 && term.utf16.count <= 40) }

    var body: some View {
        Group {
            if let info = timeline.detail, info.canManage {
                UniDirectory(.management) {
                    if let link = info.room.shareLink, term.isEmpty {
                        HStack {
                            Text("分享群名片")
                            Spacer()
                            CardTrigger(link:link,title:info.room.title,detail:info.room.about ?? "")
                        }
                    }
                    Section {
                        if !valid {
                            Text("请输入 2 至 40 个字").foregroundStyle(.secondary)
                        } else {
                            ForEach(list.rows) { row in candidate(row) }
                            RoomListTail(list:list,empty:term.isEmpty ? "可以用昵称或 ID 查找同校同学" : "没有找到匹配的同学") {
                                await load(more:$0)
                            }
                        }
                    } header: { Text(term.isEmpty ? "我的关注" : "同校同学") }
                    footer: { Text("对方接受邀请后才会加入。") }
                }
                .uniSearchBar(text: $query, prompt: "搜索同校昵称或 ID")
                .refreshable { await load() }
                .task(id:term) {
                    list.clear()
                    if !term.isEmpty { do { try await Task.sleep(for:.milliseconds(340)) } catch { return } }
                    await load()
                }
                .uniConfirmationDialog("邀请「\(selected?.nickname ?? "")」加入\(info.room.title)？",
                                    isPresented:Binding(get:{ selected != nil },set:{ if !$0 { selected = nil } }),
                                    titleVisibility:.visible,presenting:selected) { person in
                    Button("发出邀请") {
                        action.run(auth,complete:{ list.update(person.afterInvitation) }) {
                            try await APIClient.shared.groupInvite(timeline.id,uid:person.uid)
                        }
                    }
                }
            } else { UniFeedback("邀请权限已变更",systemImage:"lock") }
        }.navigationTitle("邀请同学").navigationBarTitleDisplayMode(.inline).roomStatus(action)
        .onChange(of:timeline.detail?.canManage) { _,allowed in
            if allowed != true { selected = nil; list.clear() }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in selected = nil; list.clear() }
    }

    private func candidate(_ row: RoomCandidate) -> some View {
        HStack(spacing:11) {
            UniAvatar(url:row.avatarUrl,name:row.nickname,size:42,shape:.circle)
            VStack(alignment:.leading,spacing:3) {
                Text(row.nickname).font(.body.weight(.medium)).lineLimit(1)
                Text(row.uid).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if row.canInvite {
                Button(row.actionTitle) { selected = row }.buttonStyle(UniAction()).disabled(action.busy)
            } else if row.state == "APPLIED" {
                UniNavigationLink { RoomPeople(timeline:timeline,initial:.requests) } label: {
                    Text(row.actionTitle).foregroundStyle(UniColor.link)
                }.fixedSize()
            } else {
                Text(row.actionTitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func load(more: Bool = false) async {
        guard auth.isAuthenticated, timeline.detail?.canManage == true, valid, !Task.isCancelled else { return }
        let owner = auth.authenticationRevision
        let text = term
        await list.reload(more:more) { cursor in
            do {
                let page = try await APIClient.shared.roomCandidates(timeline.id,text:text,cursor:cursor)
                guard owner == auth.authenticationRevision, text == term, timeline.detail?.canManage == true else {
                    throw CancellationError()
                }
                return page
            } catch {
                if GroupTimeline.denied(error) { list.clear(); await timeline.load() }
                throw error
            }
        }
    }
}

struct RoomAnnouncement: View {
    let timeline: GroupTimeline
    @Environment(AuthStore.self) private var auth
    @State private var action = RoomAction()
    @State private var editing = false

    var body: some View {
        Group {
            if let info = timeline.detail, info.joined {
                UniDirectory(.management) {
                    if let notice = info.notice {
                        Section {
                            VStack(alignment:.leading,spacing:20) {
                                HStack(spacing:12) {
                                    RoomIcon(theme:info.room.theme,size:46,avatarURL:info.room.avatarUrl)
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(verbatim:info.room.title).font(.headline).foregroundStyle(UniColor.ink)
                                        Text(notice.author + " 发布 · " + MessageTimeline.label(notice.publishedAt))
                                            .font(.footnote).foregroundStyle(UniColor.secondary)
                                    }
                                }.accessibilityElement(children:.combine)
                                Text(verbatim:notice.content).font(.body).foregroundStyle(UniColor.inkSoft)
                                    .lineSpacing(7).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .accessibilityIdentifier("group.notice.content")
                                Divider()
                                if notice.acknowledged {
                                    Label("我已确认",systemImage:"checkmark.circle.fill")
                                        .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
                                } else {
                                    Button("我知道了") {
                                        action.run(auth) {
                                            try await APIClient.shared.groupSeen(info.room.id,notice:notice.version)
                                            await timeline.load()
                                        }
                                    }.buttonStyle(UniPrimaryButtonStyle())
                                        .accessibilityIdentifier("group.notice.acknowledge")
                                }
                            }.padding(.vertical,10)
                        } footer: { Text("手动确认后，群主和管理员可在回执名单中看到你的确认状态。") }
                        if info.canManage {
                            Section("确认情况") {
                                UniNavigationLink { RoomPeople(timeline:timeline,initial:.seen) } label: {
                                    LabeledContent("已确认",value:"\(notice.acknowledgedCount) 人")
                                }
                                UniNavigationLink("未确认") { RoomPeople(timeline:timeline,initial:.unseen) }
                            }
                        }
                    } else { UniFeedback("还没有群公告",systemImage:"megaphone").listRowBackground(Color.clear) }
                }
                .toolbar {
                    if info.canManage { UniTopItem(placement:.primaryAction) { Button("编辑") { editing = true } } }
                }
                .refreshable { await timeline.load() }
                .fullScreenCover(isPresented:$editing) {
                    if info.canManage {
                        NavigationStack { RoomNoticeEditor(detail:info) }.environment(auth)
                    } else { CampusPageUnavailable("当前无法编辑群公告") }
                }
            } else { UniFeedback("公告已不可见",systemImage:"lock") }
        }
        .navigationTitle("群公告").navigationBarTitleDisplayMode(.inline)
        .roomStatus(action)
    }
}

private struct RoomNoticeEditor: View {
    let detail: RoomDetail
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var snapshot: CampusRoom?
    @State private var action = RoomAction()
    @State private var clearing = false
    @State private var original = ""

    var body: some View {
        UniEditor {
            Section {
                TextField("写下大家需要了解的事",text:$text,axis:.vertical).lineLimit(6...14)
            } footer: {
                Text("更新后需要成员重新确认。\(text.utf16.count)/1200")
            }
            if !original.isEmpty {
                Button("清空公告",role:.destructive) { clearing = true }
            }
        }
        .onAppear {
            if snapshot == nil {
                snapshot = detail.room
                original = detail.notice?.content ?? ""
                text = original
            }
        }
        .navigationTitle("编辑公告").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
            UniTopItem(placement:.confirmationAction) {
                Button("发布") { publish(text) }
                    .disabled(text == original || text.utf16.count > 1200 || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }
        .uniConfirmationDialog("清空后群里将不再展示这条公告",isPresented:$clearing,titleVisibility:.visible) {
            Button("清空公告",role:.destructive) { publish("") }
        }
        .roomStatus(action)
    }

    private func publish(_ value: String) {
        guard let snapshot else { return }
        action.run(auth,complete:{ dismiss() }) {
            _ = try await APIClient.shared.groupNotice(snapshot,content:value)
        }
    }
}
