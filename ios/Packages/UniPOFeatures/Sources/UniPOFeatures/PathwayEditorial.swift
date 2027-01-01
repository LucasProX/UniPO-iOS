import SwiftUI
import UniPOCore
import UniPOUI

struct PathwayCorrectionForm: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    @State private var page: CampusEditorSession?
    let topic: PathwayTopic
    let onSaved: () -> Void
    @State private var detail = ""
    @State private var working = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(topic.title).uniFont(16, weight: .semibold)
                    TextField("哪里有误？请附可查证的公开出处。", text: $detail, axis: .vertical).lineLimit(4...10)
                } footer: {
                    Text("交给本校有权限的运营人员核实，无需填写学号和联系方式。最多 500 字。")
                }
                if let failure { Text(failure).foregroundStyle(UniColor.danger) }
            }
            .disabled(working)
            .navigationTitle("提交纠错")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(working) }
                UniTopItem(placement: .confirmationAction) {
                    Button("提交") { Task { await submit() } }
                        .disabled(working || page?.isActive(page,in:auth) != true ||
                            detail.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || detail.utf16.count > 500)
                }
            }
        }
        .onAppear { if page == nil { page = CampusEditorSession(auth) } }
        .onDisappear { page = nil }
        .onChange(of:auth.authenticationRevision) { _,_ in page = nil; dismiss() }
    }

    private func submit() async {
        guard !working, let ticket = page, ticket.isActive(page,in:auth) else { return }
        working = true
        defer { if ticket.isActive(page,in:auth) { working = false } }
        do {
            _ = try await APIClient.shared.suggestPathwayCorrection(topic:topic,detail:detail,
                expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            guard ticket.isActive(page,in:auth) else { return }
            onSaved()
            dismiss()
        } catch { if ticket.isActive(page,in:auth) { failure = error.localizedDescription } }
    }
}

struct PathwayCorrectionQueue: View {
    let book: PathwayBook
    @State private var entries: [PathwayCorrection] = []
    @State private var cursor: Int64?
    @State private var failed: String?
    @State private var busy = false
    @State private var selected: PathwayCorrection?
    @State private var response = ""

    var body: some View {
        UniDirectory(.management) {
            if !busy && entries.isEmpty && failed == nil {
                UniEmptyState(icon: "tray", title: "没有待你处理的纠错")
            }
            ForEach(entries) { issue in
                VStack(alignment: .leading, spacing: 10) {
                    Text(book.map?.topics.first(where: { $0.id == issue.topic })?.title ?? issue.topic)
                        .uniFont(16, weight: .bold)
                    Text("通用第 \(issue.guideVersion) 版 · 资料编号 \(issue.ruleId.map { String($0) } ?? "无") · \(ActivityTime.short(issue.sentAt))")
                        .uniFont(12).foregroundStyle(UniColor.secondary)
                    Text(issue.detail).uniFont(15).textSelection(.enabled)
                    Button("填写处理结果") {
                        response = ""
                        selected = issue
                    }.buttonStyle(.borderless)
                }
            }
            if busy { UniBusy() }
            if let failed {
                UniErrorState(failed) { Task { await load(reset: true) } }
            } else if cursor != nil {
                Button("更多") { Task { await load(reset: false) } }.disabled(busy)
            }
        }
        .navigationTitle("本校纠错")
        .task { await load(reset: true) }
        .refreshable { await load(reset: true) }
        .fullScreenCover(item: $selected) { issue in
            NavigationStack {
                UniEditor {
                    Text(issue.detail)
                    Section {
                        TextField("处理结果或未采纳的依据", text: $response, axis: .vertical).lineLimit(3...8)
                    } footer: {
                        Text("结果以站内通知发送。需修改时，请先从相关指南维护本校原文；通用稿由编辑部随版本发布。")
                    }
                    if let failed { Text(failed).foregroundStyle(UniColor.danger) }
                    Button("发送结果并结案") { Task { await resolve(issue) } }
                        .disabled(busy || response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || response.count > 300)
                }
                .navigationTitle("处理纠错")
                .toolbar { UniTopItem(placement: .cancellationAction) { Button("取消") { selected = nil } } }
            }
        }
    }

    private func load(reset: Bool) async {
        guard !busy else { return }
        busy = true
        failed = nil
        defer { busy = false }
        do {
            let page = try await APIClient.shared.pathwayCorrections(cursor: reset ? nil : cursor)
            entries = (reset ? [] : entries) + page.items
            cursor = page.nextCursor
        } catch { failed = error.localizedDescription }
    }

    private func resolve(_ issue: PathwayCorrection) async {
        guard !busy else { return }
        busy = true
        failed = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.resolvePathwayCorrection(id: issue.id, resolution: response)
            entries.removeAll { $0.id == issue.id }
            selected = nil
        } catch { failed = error.localizedDescription }
    }
}

struct PathwayRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    let book: PathwayBook
    let map: PathwayMap
    let topic: PathwayTopic
    @State private var rules: [PathwayRule]?
    @State private var scope = "SCHOOL"
    @State private var selectedYear = 0
    @State private var eligibility = "CHECK"
    @State private var priority = "NORMAL"
    @State private var source = ""
    @State private var link = ""
    @State private var excerpt = ""
    @State private var hasDeadline = false
    @State private var deadline = Date().addingTimeInterval(86400)
    @State private var expires = Date().addingTimeInterval(7 * 86400)
    @State private var request: UUID?
    @State private var failure: String?
    @State private var confirming = false
    @State private var replacement: Replacement?
    @State private var baseline: Fields?

    private struct Fields: Equatable {
        let source, link, excerpt, eligibility, priority: String
        let deadline: Date?
        let expires: Date
    }
    private enum Replacement: Equatable {
        case scope(String), year(Int), reload
    }
    private var fields: Fields {
        Fields(source:source, link:link, excerpt:excerpt, eligibility:eligibility, priority:priority,
               deadline:hasDeadline ? deadline : nil, expires:expires)
    }
    private var busy: Bool { request != nil }
    private var changed: Bool { baseline.map { fields != $0 } ?? false }
    private var editorID: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    // Selection happens on a pushed page. Keep the old binding and version
    // intact until the editor has explicitly agreed to replace these fields.
    private var scopeSelection: Binding<String> {
        Binding(get: { scope }, set: { if $0 != scope { propose(.scope($0)) } })
    }
    private var yearSelection: Binding<Int> {
        Binding(get: { selectedYear }, set: { if $0 != selectedYear { propose(.year($0)) } })
    }

    private var scopeChoices: [(String,String)] {
        var options: [(String,String)] = []
        if map.editor {
            options.append(("SCHOOL", map.school))
            if let college = map.college { options.append(("COLLEGE", college)) }
        }
        if let major = map.major { options.append(("MAJOR", major)) }
        return options
    }
    private var entryYear: Int? { selectedYear == 0 ? nil : selectedYear }
    private var years: [Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let now = calendar.component(.year, from: Date())
        return Array(((now - 10)...(now + 1)).reversed())
    }
    private var current: PathwayRule? {
        rules?.first { $0.scope == scope && $0.entryYear == entryYear }
    }
    private var valid: Bool {
        rules != nil && !busy && ![source, link, excerpt].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && source.count <= 100 && link.count <= 512 && excerpt.count <= 1200 && expires > Date()
            && (!hasDeadline || deadline > Date())
    }

    var body: some View {
        editor
            .uniConfirmEdits(changed, busy: busy && rules != nil, title: "离开本校原文编辑？",
                             message: "本次修改尚未发布，返回后不会保留。")
            .uniConfirmationDialog("要替换当前修改吗？", isPresented: Binding(
                get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
                titleVisibility: .visible, presenting: replacement) { next in
                Button(next == .reload ? "放弃修改并重新载入" : "放弃修改并切换", role: .destructive) {
                    guard next == replacement, !busy else { return }
                    apply(next)
                }
                Button("继续编辑", role: .cancel) {}
            } message: { next in
                Text(next == .reload ? "将用最新资料替换未发布的修改。" : "切换后将载入所选范围和入学年的资料，当前修改不会保留。")
            }
            .onChange(of: editorID) { _,_ in
                request = nil
                confirming = false
                replacement = nil
                dismiss()
            }
            .onDisappear { request = nil }
    }

    private var editor: some View {
        UniEditor {
            Section {
                Text(topic.title).uniFont(17, weight: .bold)
                UniSelectionField("适用范围", selection: scopeSelection, scopeChoices)
                UniSelectionField("适用入学年", selection: yearSelection,
                                  [(0, "所有年级")] + years.map { ($0, "\(String($0)) 级") })
            } footer: {
                Text("切换范围会载入该范围最新资料。版本仅追加，原文引用须经人工核对。")
            }
            if rules != nil {
                Section("资料第 \((current?.version ?? 0) + 1) 版") {
                    TextField("发布单位与通知名称", text: $source)
                    TextField("HTTPS 原文链接", text: $link, axis: .vertical)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("原文摘录，保留条件与例外", text: $excerpt, axis: .vertical).lineLimit(4...12)
                    UniSelectionField("资格结论", selection: $eligibility,
                                      [("CHECK","按原文核对"), ("ELIGIBLE","范围匹配"), ("INELIGIBLE","本期不符合")])
                    UniSelectionField("优先级", selection: $priority,
                                      [("NORMAL","按个人方向"), ("HIGH","优先了解"), ("LOW","可以稍后")])
                }
                Section {
                    Toggle("有明确截止时间", isOn: $hasDeadline)
                    if hasDeadline { UniDateField("截止时间", selection: $deadline).environment(\.timeZone, ActivityTime.zone) }
                    UniDateField("复核期限", selection: $expires).environment(\.timeZone, ActivityTime.zone)
                } footer: {
                    Text("截止时间或复核期限任一到达后不再显示资格结论。更正时请重新核对链接、摘录和期限。")
                }
                Button("核实并发布资料") { confirming = true }.disabled(!valid)
            }
            if busy { UniBusy() }
            if let failure {
                Text(failure).foregroundStyle(UniColor.danger)
                Button("重新载入") { propose(.reload) }
            }
        }
        .disabled(busy)
        .navigationTitle("本校原文")
        .task {
            guard rules == nil else { return }
            if !map.editor { scope = "MAJOR" }
            await load()
        }
        .uniConfirmationDialog("已核对原文、适用范围和时间？", isPresented: $confirming, titleVisibility: .visible) {
            Button("确认发布") { Task { await publish() } }
            Button("取消", role: .cancel) {}
        }
    }

    private func propose(_ next: Replacement) {
        guard !busy, !confirming, replacement == nil else { return }
        if changed { replacement = next }
        else { apply(next) }
    }

    private func apply(_ next: Replacement) {
        switch next {
        case .scope(let value): scope = value
        case .year(let value): selectedYear = value
        case .reload:
            Task { await load() }
            return
        }
        failure = nil
        populate()
    }

    private func populate() {
        let existing = current
        source = existing?.sourceName ?? ""
        link = existing?.sourceUrl ?? ""
        excerpt = existing?.excerpt ?? ""
        eligibility = existing?.eligibility ?? "CHECK"
        priority = existing?.priority ?? "NORMAL"
        hasDeadline = existing?.deadlineAt != nil
        deadline = ActivityTime.parse(existing?.deadlineAt) ?? Date().addingTimeInterval(86400)
        expires = ActivityTime.parse(existing?.expiresAt) ?? Date().addingTimeInterval(7 * 86400)
        baseline = fields
    }

    private func load() async {
        guard !busy, !Task.isCancelled else { return }
        let job = UUID(), viewer = editorID
        request = job
        failure = nil
        defer { if request == job { request = nil } }
        do {
            let latest = try await APIClient.shared.editablePathwayRules(topic: topic.id)
            guard request == job, editorID == viewer, !Task.isCancelled else { return }
            rules = latest
            populate()
        } catch {
            guard request == job, editorID == viewer, !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
    }

    private func publish() async {
        guard valid, !Task.isCancelled else { return }
        let job = UUID(), viewer = editorID
        request = job
        failure = nil
        defer { if request == job { request = nil } }
        do {
            _ = try await APIClient.shared.publishPathwayRule(topic: topic.id, scope: scope, year: entryYear,
                version: current?.version ?? 0, eligibility: eligibility, priority: priority, source: source,
                url: link, excerpt: excerpt, deadline: hasDeadline ? deadline : nil, expires: expires)
            guard request == job, editorID == viewer, !Task.isCancelled else { return }
            baseline = fields
            await book.load()
            guard request == job, editorID == viewer, !Task.isCancelled else { return }
            dismiss()
        } catch {
            guard request == job, editorID == viewer, !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
    }
}
