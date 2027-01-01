import SwiftUI
import UniPOCore
import UniPOUI

struct RoomFeedback: View {
    let group: Int64
    let message: Int64
    let complete: () -> Void
    @Environment(AuthStore.self) private var auth
    @State private var reason = ""
    @State private var action = RoomAction()
    private let reasons = ["垃圾广告","骚扰辱骂","疑似诈骗","泄露隐私"]
    private var cleaned: String { reason.trimmingCharacters(in:.whitespacesAndNewlines) }

    var body: some View {
        UniEditor {
            Section("选择原因") {
                ForEach(reasons,id:\.self) { item in
                    Button { reason = item } label: {
                        HStack {
                            Text(item).foregroundStyle(.primary)
                            Spacer()
                            if item == reason { Image(systemName:"checkmark") }
                        }
                    }
                }
            }
            Section {
                TextField("填写原因，最多 96 字",text:$reason)
            } footer: { Text("交给本群有权限的管理成员处理，队列不显示举报人姓名。请勿在原因中填写私人信息。") }
        }
        .navigationTitle("举报群消息").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.confirmationAction) {
                Button("提交") {
                    let value = cleaned
                    action.run(auth,complete:complete) {
                        let row = try await APIClient.shared.roomLine(group,message:message)
                        guard !row.withdrawn, row.groupId == group, row.id == message else { throw ToolIssue("原消息已不可见") }
                        try await APIClient.shared.groupReport(row,reason:value)
                    }
                }.disabled(cleaned.isEmpty || cleaned.utf16.count>96 || cleaned.contains("\n"))
            }
        }.roomStatus(action)
    }
}

struct RoomModeration: View {
    let timeline: GroupTimeline
    @Environment(AuthStore.self) private var auth
    @State private var list = CommunityList<RoomTicket>()
    @State private var action = RoomAction()
    @State private var intent: RoomTicket?
    @State private var remove = false
    @State private var active = false
    @State private var line: RoomLine?
    private var allowed: Bool { timeline.detail?.canManage == true }

    var body: some View {
        Group {
            if allowed {
                UniDirectory(.management) {
                    ForEach(list.rows) { item in
                        Section {
                            UniNavigationLink {
                                RoomMessageView(group:timeline.id,message:item.message.id)
                            } label: {
                                VStack(alignment:.leading,spacing:7) {
                                    HStack {
                                        Text(item.message.author.name).font(.body.weight(.medium))
                                        Spacer()
                                        Text(MessageTimeline.label(item.createdAt)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(item.message.preview).lineLimit(4).font(.callout)
                                }.padding(.vertical,4)
                            }
                            Label(item.reason,systemImage:"flag").font(.subheadline)
                            HStack {
                                Button("保留消息") { remove = false; intent = item }
                                Spacer()
                                Button("移除消息",role:.destructive) { remove = true; intent = item }
                            }.buttonStyle(.borderless).frame(minHeight:38)
                        }
                    }
                    RoomListTail(list:list,empty:"没有需要处理的举报") { await load(more:$0) }
                }
                .refreshable { await load() }
                .task { await load() }
            } else { UniFeedback("管理权限已变更",systemImage:"lock") }
        }
        .navigationTitle("群消息举报").navigationBarTitleDisplayMode(.inline)
        .onAppear { active = true }
        .onDisappear { active = false }
        .onChange(of:allowed) { _,ok in if !ok { list.clear(); intent = nil } }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if active && intent == nil && !list.loading { Task { await load() } }
        }
        .uniConfirmationDialog(remove ? "移除被举报的消息？" : "保留消息并结束本次审核？",
                            isPresented:Binding(get:{ intent != nil },set:{ if !$0 { intent = nil } }),
                            titleVisibility:.visible,presenting:intent) { ticket in
            Button(remove ? "确认移除" : "确认保留",role:remove ? .destructive : nil) {
                let decision = remove
                action.run(auth,complete:{ list.remove(ticket.id) }) {
                    try await APIClient.shared.groupResolve(timeline.id,ticket:ticket.id,remove:decision)
                }
            }
        }
        .roomStatus(action)
    }

    private func load(more: Bool = false) async {
        guard allowed, !Task.isCancelled else { return }
        await list.reload(more:more) { token in
            do { return try await APIClient.shared.groupTickets(timeline.id,cursor:token) }
            catch {
                if GroupTimeline.denied(error) { list.clear(); await timeline.load() }
                throw error
            }
        }
    }
}
