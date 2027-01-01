import SwiftUI
import UniPOCore
import UniPOUI

struct RoomPollEditor: View {
    let room: CampusRoom
    let onSent: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var mode = PollMode.one
    @State private var title = ""
    @State private var labels = ["",""]
    @State private var slots: [Date] = []
    @State private var minutes = 60
    @State private var end = NewRoomPoll.minute(Date().addingTimeInterval(86400))
    @State private var obligations: [StudyBlock] = []
    @State private var localError: String?
    @State private var preview: NewRoomPoll?
    @State private var issue: String?
    @State private var adjusted = false
    @State private var discard = false
    @State private var sending = false
    @State private var sent = false

    private var changed: Bool { !title.isEmpty || !slots.isEmpty || labels.contains { !$0.isEmpty } }
    private var time: Bool { mode == .time }
    private var accent: Color { UniColor.link }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    UniChoiceBar("投票类型",selection:$mode, values: PollMode.allCases) { $0.title }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    TextField(time ? "哪天一起练习面试？" : "这次想去哪儿？",text:$title)
                        .font(.title3.weight(.semibold))
                        .accessibilityLabel("投票主题")
                } footer: {
                    Text("发送到「\(room.title)」")
                }
                if time { timeChoices } else { textChoices }
                Section {
                    UniDateField("截止时间",selection:$end,displayedComponents:[.date,.hourAndMinute])
                    if adjusted { Text("已根据最早的时段提前截止。").font(.footnote).foregroundStyle(UniColor.link) }
                } footer: {
                    Text("时间均为北京时间。群内只显示汇总票数，截止前可改选或撤票。发起人和群管理可以提前结束投票。")
                }
                if let issue { Text(issue).font(.footnote).foregroundStyle(UniColor.danger) }
            }
            .environment(\.timeZone,ActivityTime.zone)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("发起群投票").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") { if changed { discard = true } else { dismiss() } }
                }
                UniTopItem(placement:.confirmationAction) {
                    Button("预览") { prepare() }.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(changed || sending)
            .uniConfirmationDialog("放弃这项投票？",isPresented:$discard,titleVisibility:.visible) {
                Button("放弃填写",role:.destructive) { dismiss() }
            }
            .onChange(of:slots) { _,_ in correctEnd() }
            .onChange(of:mode) { _,_ in correctEnd() }
            .onChange(of:end) { _,date in
                if let first = slots.min(), date != first.addingTimeInterval(-600) { adjusted = false }
            }
            .onChange(of:auth.authenticationRevision) { _,_ in preview = nil; dismiss() }
            .onAppear {
                guard let id = auth.profile?.id else { return }
                let local = ToolLibrary(owner:id)
                localError = local.error
                obligations = local.practiceObligations(from:Date(),days:47)
            }
            .fullScreenCover(item:$preview,onDismiss:{ if sent { onSent() } }) { value in
                review(value).interactiveDismissDisabled(sending)
            }
            .tint(accent)
        }
    }

    private var textChoices: some View {
        Section("选项 · \(labels.count) / 8") {
            ForEach(labels.indices,id:\.self) { index in
                HStack {
                    Text(String(index+1)).monospacedDigit().foregroundStyle(accent)
                    TextField("选项 \(index+1)",text:Binding(
                        get:{ labels.indices.contains(index) ? labels[index] : "" },
                        set:{ if labels.indices.contains(index) { labels[index] = $0 } }))
                    if labels.count > 2 { delete(index,timed:false) }
                }
            }
            if labels.count < 8 {
                Button("添加选项",systemImage:"plus.circle") { labels.append("") }
            }
        }
    }

    private var timeChoices: some View {
        Section {
            UniCounter("每次 \(minutes) 分钟",value:$minutes,in:15...240,step:5)
            ForEach(slots.indices,id:\.self) { index in
                VStack(alignment:.leading,spacing:5) {
                    HStack {
                        UniDateField("时间 \(index+1)",selection:Binding(
                            get:{ slots.indices.contains(index) ? slots[index] : end },
                            set:{ if slots.indices.contains(index) { slots[index] = NewRoomPoll.minute($0) } }),
                            displayedComponents:[.date,.hourAndMinute])
                        delete(index,timed:true)
                    }
                    if slots.indices.contains(index), obligations.contains(where:{ $0.overlaps(slots[index],minutes:minutes) }) {
                        Label("与本机课程或日程冲突",systemImage:"clock.badge.exclamationmark")
                            .font(.footnote).foregroundStyle(UniColor.secondary)
                    }
                }
            }
            if slots.count < 8 {
                Button("添加时段",systemImage:"plus.circle") {
                    let tomorrow = Date().addingTimeInterval(86400)
                    let first = StudyClock.calendar.date(bySettingHour:19,minute:0,second:0,of:tomorrow) ?? tomorrow
                    slots.append(slots.max()?.addingTimeInterval(86400) ?? first)
                }
            }
        } header: {
            Text("候选时间 · \(slots.count) / 8")
        } footer: {
            Text(localError ?? "请提供至少两个时间。群成员可以多选。课表冲突提示只在本机显示。")
        }
    }

    private func delete(_ index:Int,timed:Bool) -> some View {
        Button(role:.destructive) {
            withAnimation(reduced ? nil : UniMotion.change) {
                if timed && slots.indices.contains(index) { slots.remove(at:index) }
                else if !timed && labels.indices.contains(index) && labels.count > 2 { labels.remove(at:index) }
            }
        } label: {
            Image(systemName:"minus.circle").frame(width:36,height:44)
        }.buttonStyle(.borderless).accessibilityLabel("移除选项 \(index+1)")
    }

    private func correctEnd() {
        guard time, let first = slots.min(), first < end else { return }
        end = first.addingTimeInterval(-600)
        adjusted = true
    }

    private func prepare() {
        issue = nil
        do { preview = try NewRoomPoll(title:title,mode:mode,end:end,minutes:minutes,labels:labels,times:slots) }
        catch { issue = error.localizedDescription }
    }

    private func review(_ value: NewRoomPoll) -> some View {
        NavigationStack {
            UniEditor {
                Section("发送到「\(room.title)」") {
                    Text(verbatim:value.title).font(.title3.bold())
                    Text(value.mode.title + (time ? " · \(value.minutes) 分钟" : "") +
                         " · " + ActivityTime.short(ActivityTime.iso(value.end)) + " 截止")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section { ForEach(value.options,id:\.self) { option in Text(verbatim:option) } }
                if let issue { Text(issue).foregroundStyle(UniColor.danger).font(.footnote) }
            }.navigationTitle("预览投票").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("修改") { preview = nil }.disabled(sending) }
                UniTopItem(placement:.confirmationAction) {
                    if sending { UniBusy() }
                    else { Button("发到群聊") { send(value) } }
                }
            }
        }
    }

    private func send(_ value: NewRoomPoll) {
        guard !sending, auth.isAuthenticated, preview?.id == value.id else { return }
        let owner = auth.authenticationRevision
        sending = true
        issue = nil
        Task { @MainActor in
            defer { sending = false }
            guard owner == auth.authenticationRevision else { return }
            do {
                let line = try await APIClient.shared.createRoomPoll(group:room.id,draft:value)
                guard owner == auth.authenticationRevision, line.groupId == room.id, preview?.id == value.id else { return }
                sent = true
                preview = nil
            } catch {
                if owner == auth.authenticationRevision { issue = error.localizedDescription }
            }
        }
    }
}
