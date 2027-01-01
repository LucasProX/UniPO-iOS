import SwiftUI
import UniPOUI
import UniPOCore

struct GovernanceView: View {
    @Environment(AuthStore.self) private var auth

    var body: some View {
        Group {
            if let owner = auth.profile?.id {
                GovernanceMenu().id("\(owner)-\(auth.authenticationRevision)")
            } else {
                UniEmptyState(icon: "person.crop.circle.badge.exclamationmark", title: "请重新登录")
            }
        }.navigationTitle("身份申请与申诉").navigationBarTitleDisplayMode(.inline)
    }
}

private struct GovernanceMenu: View {
    @State private var verifier = false
    @State private var letter = false
    @Environment(AuthStore.self) private var auth
    @State private var moderator = false
    @State private var issue: String?

    var body: some View {
        UniDirectory(.management) {
            Section {
                UniNavigationLink { ApplyIdentityView() } label: {
                    Label("申请校园身份", systemImage: "person.crop.circle.badge.plus")
                }
                UniNavigationLink { IdentityQueue(mode: "mine", title: "我的申请与授权") } label: {
                    Label("我的申请与授权", systemImage: "rectangle.and.pencil.and.ellipsis")
                }
            } footer: {
                Text("自选学校仅用于匹配校园服务。校园身份需独立核实，到期或离任后停止授权。")
            }
            Section {
                UniNavigationLink { AppealQueue(queue: false) } label: {
                    Label("我的下架记录与申诉", systemImage: "text.bubble")
                }
            } footer: {
                Text("被举报处理单下架的 PO 和评论可各申请一次复核。其他异议请使用设置中的意见反馈。")
            }
            if verifier || moderator || letter {
                Section("处理工作") {
                    if letter {
                        UniNavigationLink { LetterDeskView() } label: { Label("表白墙审核",systemImage:"envelope.open") }
                    }
                    if verifier {
                        UniNavigationLink("核验身份申请") { IdentityQueue(mode: "pending", title: "待核实身份") }
                        UniNavigationLink("在任授权与撤销") { IdentityQueue(mode: "active", title: "在任授权") }
                    }
                    if moderator { UniNavigationLink("独立复核队列") { AppealQueue(queue: true) } }
                }
            }
            if let issue { UniErrorState(issue) { Task { await load() } } }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let capabilities = try await APIClient.shared.capabilities()
            guard !Task.isCancelled else { return }
            verifier = capabilities.atSchool("student.verify", auth.profile?.schoolId)
            letter = capabilities.atSchool("letter.review", auth.profile?.schoolId)
            moderator = capabilities.canHandleReports
            issue = nil
        } catch {
            verifier = false
            letter = false
            moderator = false
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}

private struct ApplyIdentityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    @State private var role = CommunityRole.club
    @State private var organization = ""
    @State private var statement = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var submitted = false
    @State private var page: CampusEditorSession?

    private var hasApplication: Bool {
        !submitted && [organization, statement].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var applicant: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    var body: some View {
        UniEditor {
            Section {
                UniSelectionField("身份", selection: $role, values: CommunityRole.allCases, inline: true) { $0.title }
                if role == .mentor || role == .representative { Text(auth.profile?.major ?? "请先在资料中选择专业") }
                if role == .collegeCouncil { Text(auth.profile?.college ?? "请先在资料中选择学院") }
            } footer: { Text(role.rights) }
            Section {
                TextField("院系、组织或社团全名", text: $organization)
                TextField("职责、任期与核验途径", text: $statement, axis: .vertical).lineLimit(4...10)
                Text("组织 \(organization.count)/80 · 说明 \(statement.count)/300").uniFont(12).foregroundStyle(.secondary)
            } footer: {
                Text("仅提交核验线索。请勿填写身份证号、学号、电话、链接或他人资料。平台或有权限的学生组织将独立核实授权来源。")
            }
            Button("提交申请") { Task { await submit() } }
                .disabled(page?.isActive(page,in:auth) != true || !organization.suitable(80) || !statement.suitable(300) || busy ||
                          ([CommunityRole.mentor, .representative].contains(role) && auth.profile?.majorId == nil) ||
                          (role == .collegeCouncil && auth.profile?.collegeId == nil))
            if let issue { Text(issue).foregroundStyle(UniColor.danger) }
        }
        .navigationTitle("申请校园身份")
        .onAppear { if page == nil { page = CampusEditorSession(auth) } }
        .onDisappear { page = nil }
        .onChange(of:applicant) { _,_ in page = nil; dismiss() }
        .disabled(busy || submitted)
        .uniConfirmEdits(hasApplication, busy: busy, title: "离开身份申请？",
                         message: "申请还没有提交，返回后不会保留填写的组织和核验说明。")
        .uniAlert("申请已送达", isPresented: $submitted) {
            Button("完成") { dismiss() }
        } message: { Text("可在「我的申请与授权」里查看进度。") }
    }

    @MainActor private func submit() async {
        guard !busy, !submitted, let ticket = page, ticket.isActive(page,in:auth) else { return }
        busy = true
        defer { if ticket.isActive(page,in:auth) { busy = false } }
        do {
            _ = try await APIClient.shared.applyForRole(role, organization: organization, statement: statement,
                                                        expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            guard ticket.isActive(page,in:auth) else { return }
            submitted = true
        } catch { if ticket.isActive(page,in:auth) { issue = error.localizedDescription } }
    }
}

private extension String {
    func suitable(_ maxCount: Int) -> Bool {
        !trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && utf16.count <= maxCount
    }
}

struct IdentityQueue: View {
    let mode: String
    let title: String
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var rows: [IdentityRequest] = []
    @State private var cursor: String?
    @State private var issue: String?
    @State private var generation = 0
    @State private var loading = true

    var body: some View {
        UniDirectory(.management) {
            if mode == "expiring" {
                Text("未来 30 天内任期届满。请与负责人确认交接安排，权限将在到期时自动失效。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                UniNavigationLink {
                    IdentityActions(request: row, mine: mode == "mine")
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.organization).uniFont(16, weight: .semibold)
                        Text(row.scope + " · " + row.roleLabel).uniFont(13).foregroundStyle(.secondary)
                        if ActivityTime.parse(row.expiresAt) != nil {
                            Text("任期至 \(termDate(row.expiresAt))").font(.footnote).foregroundStyle(.secondary)
                        }
                        UniChip(row.statusText, tint: UniColor.blue)
                    }
                }
            }
            if let issue { UniErrorState(issue) { Task { await load(reset: true) } } }
            else if loading { UniLoadingState("读取申请…") }
            else if rows.isEmpty { UniEmptyState(icon: "checkmark.circle", title: "暂无申请记录") }
            else if cursor != nil { Button("加载更多") { Task { await load(reset: false) } } }
        }
        .navigationTitle(title)
        .task(id:"\(auth.authenticationRevision)-\(auth.profile?.schoolId ?? 0)-\(phase == .active)") {
            generation += 1
            rows = []
            cursor = nil
            if phase == .active { await load(reset:true) }
        }
        .refreshable { await load(reset: true) }
    }

    @MainActor private func load(reset: Bool) async {
        guard reset || (!loading && cursor != nil) else { return }
        generation += 1
        let token = generation
        loading = true
        issue = nil
        defer { if token == generation { loading = false } }
        do {
            let page = try await APIClient.shared.governanceApplications(mode: mode, cursor: reset ? nil : cursor)
            guard token == generation && !Task.isCancelled else { return }
            rows = reset ? page.items : rows + page.items
            cursor = page.nextCursor
        } catch {
            if token == generation && !Task.isCancelled { issue = error.localizedDescription; rows = [] }
        }
    }
}

private struct IdentityActions: View {
    let request: IdentityRequest
    let mine: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var method = "OFFICIAL_CHANNEL"
    @State private var reference = ""
    @State private var checked = false
    @State private var expires = Date().addingTimeInterval(90 * 86400)
    @State private var latestDate = Date().addingTimeInterval(365 * 86400)
    @State private var reason = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var pendingAction: String?

    private var stillPending: Bool { request.status == "PENDING" }
    private var verification: Bool { stillPending && !mine }
    private var verificationMethods: [(String, String)] {
        var choices = [("OFFICIAL_CHANNEL", "机构公开渠道"), ("SIGNED_LETTER", "正式授权函")]
        if request.role != CommunityRole.school.rawValue { choices.append(("IN_PERSON", "当面核实")) }
        return choices
    }

    var body: some View {
        UniEditor {
            Section(request.statusText) {
                Text(request.organization).uniFont(17, weight: .bold)
                Text(request.scope + " · " + request.roleLabel)
                if let uid = request.applicantUid { Text("申请人 UID " + uid) }
                Text(request.statement)
                if let reference = request.reference { Text("核验编号 " + reference) }
                if let reason = request.decision { Text("处理说明 · " + reason) }
                if let time = request.expiresAt { Text("到期时间 " + displayDate(time)) }
            }
            if verification {
                Section {
                    UniSelectionField("核验方式", selection: $method, verificationMethods, inline: true)
                    TextField("凭据编号（4 至 100 字）", text: $reference)
                    UniDateField("到期", selection: $expires, in: Date()...max(latestDate, Date().addingTimeInterval(1)))
                        .environment(\.timeZone, ActivityTime.zone)
                    Toggle("我已核实主体、范围、期限与撤销联系人", isOn: $checked)
                } footer: {
                    Text("按北京时间授权，期限最多一年，受托核验不能超过你的任期。凭据编号仅供管理员复核，不填个人证件或联系方式。")
                }
            }
            if stillPending || request.status == "APPROVED" {
                Section {
                    TextField(mine ? "取消或放弃原因" : "处理理由（申请人可见）", text: $reason, axis: .vertical)
                        .lineLimit(2...6)
                    if verification {
                        action("通过并授予权限", "APPROVE")
                            .disabled(!checked || !reference.suitable(100) || reference.trimmingCharacters(in: .whitespacesAndNewlines).count < 4)
                        action("退回申请", "REJECT")
                    } else if stillPending {
                        action("取消申请", "CANCEL")
                    } else {
                        action(mine ? "放弃这项授权" : "撤销这项授权", mine ? "SURRENDER" : "REVOKE")
                    }
                } footer: { Text("理由必填，最多 180 字。撤销后需重新申请。") }
            }
            if let issue { Text(issue).foregroundStyle(UniColor.danger) }
        }
        .disabled(busy)
        .navigationTitle("身份详情")
        .task {
            guard verification, let access = try? await APIClient.shared.capabilities(),
                  access.platformRole != "ADMIN", !Task.isCancelled else { return }
            let limits = (access.grants ?? []).filter {
                ["STUDENT_UNION","SCHOOL_OPERATOR"].contains($0.role) && $0.current(at: Date())
            }.compactMap { ActivityTime.parse($0.expiresAt) }
            if let last = limits.max() {
                latestDate = min(latestDate, last)
                expires = min(expires, latestDate)
            }
        }
        .uniAlert("确认处理这项申请或授权？", isPresented: Binding(get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }), presenting: pendingAction) { action in
            Button("确认") { Task { await decide(action) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text(request.organization + " · " + request.roleLabel + "\n" + reason) }
    }

    private func displayDate(_ time: String) -> String {
        guard let date = ActivityTime.parse(time) else { return time }
        let formatter = DateFormatter()
        formatter.timeZone = ActivityTime.zone
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func action(_ title: String, _ code: String) -> some View {
        Button(title) { pendingAction = code }.disabled(!reason.suitable(180))
    }

    @MainActor private func decide(_ action: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await APIClient.shared.decideIdentity(request.id, action: action, reason: reason, method: method,
                                                         reference: reference, expiresAt: ActivityTime.iso(expires))
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

private struct AppealQueue: View {
    let queue: Bool
    @State private var rows: [AppealRecord] = []
    @State private var cursor: String?
    @State private var generation = 0
    @State private var loading = true
    @State private var issue: String?

    var body: some View {
        UniDirectory(.management) {
            ForEach(rows) { appeal in
                UniNavigationLink { AppealActions(record: appeal, reviewing: queue) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(appeal.targetType == "POST" ? "PO 下架" : "评论隐藏")
                            .uniFont(16, weight: .semibold)
                        Text(appeal.excerpt ?? "原文摘录不可用").lineLimit(3).uniFont(14)
                        UniChip(appeal.statusText, tint: UniColor.blue)
                    }
                }
            }
            if let issue { UniErrorState(issue) { Task { await load(reset: true) } } }
            else if loading { UniLoadingState("正在读取…") }
            else if rows.isEmpty { UniEmptyState(icon: "text.bubble", title: queue ? "暂无待复核申诉" : "暂无下架记录") }
            else if cursor != nil { Button("加载更多") { Task { await load(reset: false) } } }
        }
        .navigationTitle(queue ? "独立复核" : "我的申诉")
        .task { await load(reset: true) }
        .refreshable { await load(reset: true) }
    }

    @MainActor private func load(reset: Bool) async {
        guard reset || (!loading && cursor != nil) else { return }
        generation += 1
        let token = generation
        issue = nil
        loading = true
        defer { if token == generation { loading = false } }
        do {
            let page = try await APIClient.shared.governanceAppeals(queue: queue, cursor: reset ? nil : cursor)
            guard token == generation && !Task.isCancelled else { return }
            rows = reset ? page.items : rows + page.items
            cursor = page.nextCursor
        } catch {
            if token == generation && !Task.isCancelled { issue = error.localizedDescription; rows = [] }
        }
    }
}

private struct AppealActions: View {
    let record: AppealRecord
    let reviewing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var restore: Bool?
    @State private var confirmSubmit = false

    var body: some View {
        UniEditor {
            Section(record.statusText) {
                Text(record.excerpt ?? "原文摘录不可用")
                if let at = record.removedAt { Text("下架时间 " + ActivityTime.short(at)) }
                if let statement = record.statement { Text("申诉说明 · " + statement) }
                if let decision = record.decision { Text("复核结论 · " + decision) }
            }
            if reviewing {
                Section {
                    TextField("复核理由（作者可见）", text: $text, axis: .vertical).lineLimit(3...8)
                    Button("恢复内容") { restore = true }.disabled(!text.suitable(200))
                    Button("维持原处理") { restore = false }.disabled(!text.suitable(200))
                } footer: { Text("作者将收到这段说明。最多 200 字，不得包含举报人或其他内部信息。") }
            } else if record.status == "ELIGIBLE" {
                Section {
                    TextField("说明需要复核的事实与依据", text: $text, axis: .vertical).lineLimit(4...12)
                    Button("申请独立复核") { confirmSubmit = true }.disabled(!text.suitable(500))
                } footer: { Text("此记录只能申诉一次。最多 500 字，不要提交证件、联系方式或私人资料。") }
            }
            if let issue { Text(issue).foregroundStyle(UniColor.danger) }
        }
        .navigationTitle("申诉详情")
        .disabled(busy)
        .uniAlert("确认提交申诉？", isPresented: $confirmSubmit) {
            Button("提交") { Task { await send(nil) } }
            Button("取消", role: .cancel) {}
        }
        .uniAlert("确认独立复核结论？", isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } }),
               presenting: restore) { value in
            Button(value ? "恢复内容" : "维持原处理") { Task { await send(value) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text(text) }
    }

    @MainActor private func send(_ restore: Bool?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let restore {
                _ = try await APIClient.shared.decideAppeal(caseID: record.id, restore: restore, reason: text)
            } else {
                _ = try await APIClient.shared.submitAppeal(caseID: record.id, statement: text)
            }
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
