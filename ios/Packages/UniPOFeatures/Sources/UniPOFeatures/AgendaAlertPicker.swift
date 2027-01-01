import SwiftUI
import UniPOCore
import UniPOUI

struct AgendaAlertPicker: View {
    @Binding var lead: Int?
    @Binding var requesting: Bool
    let date: Date
    @Environment(\.scenePhase) private var phase
    @State private var warning: String?
    @State private var ticket = UUID()
    @State private var authorized = false

    static func choices(at date: Date, selected: Int?, now: Date = Date()) -> [(Int, String)] {
        let leads = AgendaTiming.options(at: date, selected: selected, now: now)
        return [(-1, "不提醒")] + leads.map { minutes in
            let valid = AgendaTiming.valid(at: date, lead: minutes, now: now)
            return (minutes, AgendaTiming.label(minutes) + (valid ? "" : " · 已过"))
        }
    }

    var body: some View {
        TimelineView(.periodic(from:.now,by:15)) { context in
            let now = max(Date(),context.date)
            VStack(alignment:.leading,spacing:8) {
                // Keep the permission request on this page. Leaving it invalidates the ticket.
                UniSelectionField("本机提醒", selection: Binding<Int>(get: { lead ?? -1 }, set: choose),
                                  Self.choices(at: date, selected: lead, now: now), inline: true,
                                  isEnabled: { $0 == -1 || AgendaTiming.valid(at: date, lead: $0) })
                    .disabled(requesting)
                if let lead, !AgendaTiming.valid(at:date,lead:lead,now:now) {
                    Text("原设定为\(AgendaTiming.label(lead))，提醒时间已过。请重新选择或关闭。")
                        .foregroundStyle(UniColor.secondary).font(.footnote)
                } else if let warning {
                    Text(warning).font(.footnote).foregroundStyle(UniColor.secondary)
                } else if lead != nil {
                    Text(authorized ? "仅在本机提醒，课程和日程按时间先后安排近期的 48 条。" :
                         "系统通知尚未开启，手机无法提醒。请在设置中允许通知，或选择不提醒。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if date <= now {
                    Text("该时间已过，调整日期后可设置提醒。").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of:date) { _,_ in ticket = UUID(); requesting = false; warning = nil }
        .onDisappear { ticket = UUID(); requesting = false }
        .task(id:phase) {
            if phase == .active {
                let allowed = await CourseAlerts.shared.authorized()
                if !Task.isCancelled { authorized = allowed; if allowed { warning = nil } }
            }
        }
    }

    private func choose(_ value:Int) {
        let current = UUID()
        ticket = current
        warning = nil
        guard value >= 0 else { lead = nil; requesting = false; return }
        requesting = true
        Task {
            let answer = await CourseAlerts.shared.authorize()
            guard ticket == current else { return }
            requesting = false
            authorized = answer
            guard answer else { warning = "系统通知未开启，未更改原设置。"; return }
            guard AgendaTiming.valid(at:date,lead:value) else {
                warning = "选择的提醒时间已过，请重新选择。"
                return
            }
            lead = value
        }
    }
}

/// The calendar and detail page always read the same device preference.
struct DiaryAlertButton: View {
    let reminder: CampusAppointment.Reminder
    var compact = false
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var slot: AgendaReminders.Slot?
    @State private var editing = false
    @State private var failure: String?
    @State private var allowed = false
    private var file: AgendaReminderFile? { AgendaReminderFile(auth) }

    var body: some View {
        if let file, let target = AgendaReminders.Target(reminder.link) {
            let label = AgendaTiming.label(slot?.lead)
            let enabled = slot?.active == true && slot?.date == reminder.date && allowed && AgendaTiming.valid(at:reminder.date,lead:slot?.lead)
            Button {
                do { slot = try file.load()[target]; editing = true }
                catch { failure = error.localizedDescription }
            } label: {
                HStack(spacing:8) {
                    Image(systemName:enabled ? "bell.fill":"bell")
                    if !compact {
                        Text("本机提醒")
                        Spacer()
                        Text(label + (slot != nil && !enabled ? " · 待核对" : ""))
                            .foregroundStyle(.secondary)
                    }
                }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("本机提醒，" + label + (slot != nil && !enabled ? "，待核对" : ""))
            .task(id:"\(file.owner):\(file.school):\(phase == .active):\(target.key)") {
                guard phase == .active else { return }
                let granted = await CourseAlerts.shared.authorized()
                guard !Task.isCancelled else { return }
                allowed = granted
                if !editing { slot = try? file.load()[target] }
            }
            .onReceive(NotificationCenter.default.publisher(for:.localAgendaChanged)) { _ in
                if !editing { slot = try? file.load()[target] }
            }
            .fullScreenCover(isPresented:$editing,onDismiss:{
                slot = try? file.load()[target]
                Task { allowed = await CourseAlerts.shared.authorized() }
            }) {
                DiaryAlertEditor(file:file,reminder:reminder,target:target,original:slot)

            }
            .onChange(of:reminder) { _,_ in editing = false }
            .uniAlert("无法读取提醒",isPresented:Binding(get:{ failure != nil },set:{ if !$0 { failure = nil } })) {
                Button("好",role:.cancel) {}
            } message: { Text(failure ?? "") }
        }
    }
}

private struct DiaryAlertEditor: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    let file: AgendaReminderFile
    @State private var reminder: CampusAppointment.Reminder
    let target: AgendaReminders.Target
    private var date: Date { reminder.date }
    let original: AgendaReminders.Slot?
    @State private var lead: Int?
    @State private var requesting = false
    @State private var saving = false
    @State private var failure: String?
    @State private var visible = false

    init(file:AgendaReminderFile,reminder:CampusAppointment.Reminder,target:AgendaReminders.Target,original:AgendaReminders.Slot?) {
        self.file = file
        _reminder = State(initialValue:reminder)
        self.target = target
        self.original = original
        _lead = State(initialValue:original?.lead)
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(BulletinDraft.campusStamp(date)).font(.headline)
                    AgendaAlertPicker(lead:$lead,requesting:$requesting,date:date)
                } footer: { Text("只调整这台手机的通知，站内消息和日程时间保持不变。") }
                if let failure { Text(failure).foregroundStyle(UniColor.danger) }
            }
            .disabled(saving)
            .navigationTitle("日程提醒").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                UniTopItem(placement:.confirmationAction) {
                    Button("保存") { Task { await save() } }.disabled(saving || requesting || !AgendaTiming.valid(at:date,lead:lead))
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of:auth.authenticationRevision) { _,_ in dismiss() }
        .onChange(of:auth.profile?.schoolId) { _,_ in dismiss() }
    }

    private func save() async {
        guard !saving, !requesting, file == AgendaReminderFile(auth), visible,
              target == AgendaReminders.Target(reminder.link), !auth.isSessionRecoveryPending else { return }
        let revision = auth.authenticationRevision
        let viewer = TeamViewer(auth)
        saving = true
        defer { saving = false }
        do {
            if lead != nil {
                guard await CourseAlerts.shared.authorize() else { throw ToolIssue("系统通知未开启，请允许通知或选择不提醒。") }
                guard file == AgendaReminderFile(auth), revision == auth.authenticationRevision, visible else { return }
                let current: CampusAppointment?
                switch reminder.link {
                case .bulletin(let id):
                    let detail = try await APIClient.shared.bulletin(id:id)
                    current = CampusAppointment.deadline(detail.current)
                case .guide(let id):
                    let result = try await APIClient.shared.pathways()
                    current = result.topics.first { $0.id == id }.flatMap(CampusAppointment.plan)
                case .activity(let id):
                    let result = try await APIClient.shared.activity(id:id)
                    guard !Task.isCancelled, visible, result.id == id, viewer == TeamViewer(auth) else { return }
                    current = CampusAppointment.event(result)
                    if current?.reminder != reminder {
                        try ActivityDiaryChange.receive(result,auth:auth,viewer:viewer,announce:true)
                    }
                default: current = nil
                }
                guard current?.reminder == reminder else {
                    throw ToolIssue("这项日程已经改变，请返回刷新后核对。")
                }
            }
            guard file == AgendaReminderFile(auth), revision == auth.authenticationRevision, visible, !Task.isCancelled else { return }
            try file.save { try $0.set(target,date:date,lead:lead,replacing:original,edition:reminder.version) }
            dismiss()
        } catch { if visible { failure = error.localizedDescription } }
    }
}
