import SwiftUI
import UniPOCore
import UniPOUI

/// A profile can change schools without a new authentication revision.
struct TeamViewer: Hashable {
    let revision: UInt64
    let user: Int64?
    let school: Int64?

    @MainActor init(_ auth: AuthStore) {
        revision = auth.authenticationRevision
        user = auth.profile?.id
        school = auth.profile?.schoolId
    }
}

extension TeamAppointment {
    var currentTerm: Bool {
        guard state == "INVITED" || state == "ACTIVE",
              let end = ActivityTime.parse(expiresAt) else { return false }
        return end > Date()
    }
}

/// Permission and version conflicts require a fresh snapshot. A validation error keeps the form editable.
func teamNeedsReview(_ error: Error) -> Bool {
    guard let api = error as? APIError else { return false }
    switch api {
    case .unauthorized: return true
    case .server(_,_,let status): return [401,403,404,409].contains(status)
    default: return false
    }
}

struct AppointmentCard: View {
    let seat: TeamAppointment
    let manager: Bool
    let refresh: @MainActor () async -> Void
    @State private var decision: TeamAppointment.Decision?
    @State private var reason = ""
    @State private var saving = false
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth

    private var status: String {
        if !seat.active { return "待接任" }
        return seat.needsAcceptance ? "待确认" : "在任"
    }
    private var affirmative: String { seat.active ? "接受新增权限" : "确认接任" }
    private func actionTitle(_ command: TeamAppointment.Decision) -> String {
        switch command {
        case .accept: return affirmative
        case .leave: return "主动离任"
        case .decline: return "婉拒邀请"
        case .revoke: return seat.active ? "结束任职" : "撤回邀请"
        }
    }
    private func note(_ command: TeamAppointment.Decision) -> String {
        switch command {
        case .accept:
            return "\(seat.teamName) · \(seat.title)\n\(StudentPower.describe(seat.offered))\n只对本届组织的活动生效，可随时离任。"
        case .leave: return "你会立即失去该组织的任职权限，请先完成交接。"
        case .decline: return "负责人会收到通知，24 小时内无法再次邀请你。"
        case .revoke: return "确认后立即收回相关权限，处理原因会告知对方。"
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:9) {
                if manager && !dynamicType.isAccessibilitySize {
                    UniAvatar(url:seat.avatarUrl,name:seat.nickname,size:40,shape:.circle)
                }
                VStack(alignment:.leading,spacing:3) {
                    Text(manager ? seat.nickname : seat.teamName).font(.headline)
                    Text(seat.title + " · " + (manager ? seat.uid : "负责人 \(seat.leaderName)"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                Text(status).font(.caption.weight(.medium)).foregroundStyle(seat.needsAcceptance ? UniColor.link : UniColor.secondary)
            }
            Text(seat.reason).font(.subheadline)
            if seat.active {
                Text("当前分工  " + (seat.powers.isEmpty ? "暂无权限" : StudentPower.describe(seat.powers)))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if seat.needsAcceptance {
                Text((seat.active ? "新增工作  " : "负责工作  ") + StudentPower.describe(seat.additions))
                    .font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
            }
            Text("任期至 \(termDate(seat.expiresAt))").font(.footnote).foregroundStyle(.secondary)
            if let problem { Text(problem).font(.footnote).foregroundStyle(UniColor.danger) }
            Divider()
            if !seat.currentTerm { Text("任期已结束").font(.footnote).foregroundStyle(.secondary) }
            else if saving { UniBusy() }
            else {
                let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
                layout {
                    if manager {
                        Button(actionTitle(.revoke),role:.destructive) { decision = .revoke }
                            .buttonStyle(.borderless)
                    } else {
                        Button(actionTitle(seat.active ? .leave : .decline)) { decision = seat.active ? .leave : .decline }
                            .buttonStyle(.borderless).tint(Color.secondary)
                        if !dynamicType.isAccessibilitySize { Spacer() }
                        if seat.canConfirm {
                            Button(affirmative) { decision = .accept }.buttonStyle(UniAction(primary:true))
                        } else if seat.needsAcceptance {
                            Text("请更新客户端后确认").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical,7)
        .uniAlert(decision.map(actionTitle) ?? "确认操作",
               isPresented:Binding(get:{ decision != nil },set:{ if !$0 { decision = nil } }),presenting:decision) { command in
            if command == .revoke {
                TextField("原因（对方可见）", text:$reason, axis:.vertical)
                    .textFieldStyle(.plain)
                    .uniFont(15)
                    .foregroundStyle(UniColor.ink)
                    .lineLimit(1...4)
                    .padding(12)
                    .background(UniColor.paper, in:RoundedRectangle(cornerRadius:12, style:.continuous))
            }
            Button(actionTitle(command),role:command == .accept ? nil : .destructive) {
                Task { await send(command) }
            }
            Button("取消",role:.cancel) { reason = "" }
        } message: { command in Text(note(command)) }
        .onChange(of:seat) { _,_ in decision = nil; reason = ""; problem = nil }
        .onChange(of:phase) { _,next in
            if next != .active { decision = nil }
            if next == .background { reason = ""; problem = nil }
        }
    }

    @MainActor private func send(_ command: TeamAppointment.Decision) async {
        guard !saving, phase == .active, auth.isAuthenticated else { return }
        guard seat.permits(command,viewer:auth.profile?.publicUid,managing:manager) else {
            await refresh()
            return
        }
        let note = reason.trimmingCharacters(in:.whitespacesAndNewlines)
        guard command != .revoke || (1...120).contains(note.utf16.count) else {
            problem = "请填写 120 字以内的处理原因。"; return
        }
        let viewer = TeamViewer(auth)
        saving = true
        problem = nil
        defer { saving = false }
        do {
            try await APIClient.shared.decideAppointment(seat,decision:command,reason:note)
            guard viewer == TeamViewer(auth) else { return }
            if !manager { DutyLetterRequest(viewer: viewer).post() }
            reason = ""
            await refresh()
        } catch {
            guard viewer == TeamViewer(auth) else { return }
            problem = error.localizedDescription
            if teamNeedsReview(error) { await refresh() }
        }
    }
}

struct PositionEditor: View {
    let duty: StudentDuty
    let position: TeamPosition?
    let recheck: @MainActor () async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    @State private var title: String
    @State private var powers: Set<StudentPower>
    @State private var saving = false
    @State private var problem: String?

    init(duty: StudentDuty, position: TeamPosition?, recheck: @escaping @MainActor () async -> Void) {
        self.duty = duty
        self.position = position
        self.recheck = recheck
        _title = State(initialValue:position?.title ?? "")
        _powers = State(initialValue:Set(StudentPower.values(position?.powers ?? [])))
    }

    private var valid: Bool {
        guard phase == .active, duty.leader, duty.active(), duty.schoolId == auth.profile?.schoolId else { return false }
        let name = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...24).contains(name.utf16.count), !powers.isEmpty else { return false }
        guard let position else { return true }
        return name != position.title || Set(position.powers) != Set(powers.map(\.rawValue))
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    TextField("例如活动策划、报名值班",text:$title)
                } header: { Text("职位名称") }
                  footer: { Text("限 24 字。仅用于组织分工，不会成为校方认证。") }
                Section {
                    ForEach(StudentPower.allCases,id:\.self) { power in
                        Toggle(isOn:Binding(
                            get:{ powers.contains(power) },
                            set:{ on in powers = StudentPower.selecting(power,on:on,in:powers) }
                        )) {
                            VStack(alignment:.leading,spacing:4) {
                                Text(power.label)
                                Text(power.detail).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("工作权限 · 限本组织活动") }
                  footer: { Text("移除的权限立即失效。新增权限需要成员再次接受。") }
                if let problem { Text(problem).foregroundStyle(UniColor.danger) }
            }
            .disabled(saving)
            .navigationTitle(position == nil ? "新建职位" : "编辑职位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                UniTopItem(placement:.confirmationAction) {
                    if saving { UniBusy() }
                    else { Button("保存") { Task { await save() } }.disabled(!valid) }
                }
            }
        }.interactiveDismissDisabled(saving)
    }

    @MainActor private func save() async {
        guard valid && !saving else { return }
        let viewer = TeamViewer(auth)
        saving = true
        problem = nil
        defer { saving = false }
        do {
            try await APIClient.shared.savePosition(team:duty.id,previous:position,title:title,powers:powers)
            guard viewer == TeamViewer(auth) else { return }
            dismiss()
        } catch {
            guard viewer == TeamViewer(auth) else { return }
            problem = error.localizedDescription
            if teamNeedsReview(error) { await recheck() }
        }
    }
}

struct InviteStudent: View {
    let duty: StudentDuty
    let position: TeamPosition
    let recheck: @MainActor () async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    @State private var uid = ""
    @State private var reason = ""
    @State private var end: Date
    @State private var saving = false
    @State private var problem: String?

    init(duty: StudentDuty, position: TeamPosition, recheck: @escaping @MainActor () async -> Void) {
        self.duty = duty
        self.position = position
        self.recheck = recheck
        let limit = ActivityTime.parse(duty.expiresAt) ?? .distantPast
        _end = State(initialValue:min(limit,Date().addingTimeInterval(90*86400)))
    }

    private var valid: Bool {
        guard phase == .active, duty.leader, duty.active(), duty.schoolId == auth.profile?.schoolId,
              let limit = ActivityTime.parse(duty.expiresAt), end <= limit && end > Date() else { return false }
        return (1...64).contains(uid.trimmingCharacters(in:.whitespacesAndNewlines).utf16.count)
          && (1...120).contains(reason.trimmingCharacters(in:.whitespacesAndNewlines).utf16.count)
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text("\(duty.name) · \(position.title)").font(.headline)
                    Text(StudentPower.describe(position.powers)).font(.subheadline).foregroundStyle(.secondary)
                }
                Section("邀请同学") {
                    TextField("名片上的公开 ID",text:$uid).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("请介绍这段时间需要负责的工作",text:$reason,axis:.vertical).lineLimit(3...6)
                }
                Section {
                    UniDateField("任期截止",selection:$end,in:...(ActivityTime.parse(duty.expiresAt) ?? end))
                } footer: {
                    Text("最晚至 \(termDate(duty.expiresAt))。对方接任后才会获得权限。")
                }
                if let problem { Text(problem).foregroundStyle(UniColor.danger) }
            }
            .disabled(saving)
            .navigationTitle("邀请同学").navigationBarTitleDisplayMode(.inline)
            .environment(\.timeZone,ActivityTime.zone)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                UniTopItem(placement:.confirmationAction) {
                    if saving { UniBusy() }
                    else { Button("发送邀请") { Task { await send() } }.disabled(!valid) }
                }
            }
        }.interactiveDismissDisabled(saving)
    }

    @MainActor private func send() async {
        guard valid && !saving else { return }
        let viewer = TeamViewer(auth)
        saving = true
        problem = nil
        defer { saving = false }
        do {
            try await APIClient.shared.inviteToPosition(team:duty.id,position:position,uid:uid,until:end,reason:reason)
            guard viewer == TeamViewer(auth) else { return }
            dismiss()
        } catch {
            guard viewer == TeamViewer(auth) else { return }
            problem = error.localizedDescription
            if teamNeedsReview(error) { await recheck() }
        }
    }
}
