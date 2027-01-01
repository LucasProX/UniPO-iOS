import SwiftUI
import UniformTypeIdentifiers
import UniPOCore
import UniPOUI

struct PilotJournalView: View {
    @Environment(AuthStore.self) private var auth

    var body: some View {
        Group {
            if let owner = auth.profile?.id, !auth.isSessionRecoveryPending {
                PilotForm(owner: owner).id("\(owner)-\(auth.authenticationRevision)")
            } else {
                UniEmptyState(icon: "lock", title: "本机试点记录已锁定",
                              message: "请先登录原账号。访客不会留下试点记录。")
            }
        }
        .navigationTitle("本机试点记录")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
    }
}

@MainActor
private struct PilotForm: View {
    let owner: Int64
    @Environment(\.scenePhase) private var phase
    @State private var session: PilotSession?
    @State private var loading = true
    @State private var unreadable = false
    @State private var person = ""
    @State private var batch: PilotBatch?
    @State private var channel: PilotChannel?
    @State private var days = 30
    @State private var agreed = false
    @State private var subject = ""
    @State private var action: PilotTaskAction?
    @State private var origin: PilotOrigin?
    @State private var preview: PilotCSV?
    @State private var exporting = false
    @State private var withdrawing = false
    @State private var message: String?

    var body: some View {
        UniEditor {
            if loading {
                UniLoadingState("正在检查本机记录…")
            } else if unreadable {
                UniErrorState("无法读取本机记录。请解锁设备后重试，原文件不会被覆盖。") { reload() }
                withdrawal
            } else if let session {
                summary(session)
                walkthrough
                exportSection
                withdrawal
            } else {
                enrollment
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { reload() }
        .onChange(of: phase) { _, next in
            if next == .active { reload() }
            if next == .background { clearPreview() }
        }
        .task(id: session?.expiresAt) {
            guard let expiry = session?.expiresAt else { return }
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled else { return }
            reload()
        }
        .uniConfirmationDialog("撤回并删除此账号在本机的全部试点记录？", isPresented: $withdrawing,
                            titleVisibility: .visible) {
            Button("撤回并清除", role: .destructive) { withdraw() }
            Button("取消", role: .cancel) {}
        }
        .uniAlert("试点记录", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("知道了") { message = nil }
        } message: { Text(message ?? "") }
        .fileExporter(isPresented: $exporting, document: preview,
                      contentType: .commaSeparatedText, defaultFilename: "events") { result in
            clearPreview()
            switch result {
            case .success: message = "已保存一份副本。撤回记录时也请删除导出的文件。"
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { message = "保存失败，请重新预览后再试。" }
            }
        }
    }

    @ViewBuilder
    private var enrollment: some View {
        Section {
            Label("默认关闭 · 参加与否不影响使用", systemImage: "lock.shield")
                .uniFont(16, weight: .semibold)
            Text("用于了解校园事项是否好找、是否值得再次使用。只在本机记录研究编号、批次、渠道、同意时间和期限，以及从首页进入工具页、成功保存完整背景和自愿填写的走查动作。每条动作含编号、时间和来源。")
            Text("不记录姓名、账号、学校、文件或内容。研究编号和时间仍可能关联到你。请先向组织者确认用途、谁能查看、最晚删除日和退出方式。")
            Text("不自动上传。你可以预览后自行保存，也可以随时撤回。本机记录到期即停用，若设备未运行应用，待下次打开时删除。")
        }
        Section("按试点组织者提供的信息填写") {
            TextField("研究编号 u_…", text: $person)
                .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !person.isEmpty && !PilotJournal.validPerson(person) {
                Text("只接受 u_ 后接 3–24 位小写字母或数字，不能连续输入 7 位数字。")
                    .uniFont(13).foregroundStyle(UniColor.danger)
            }
            VStack(alignment:.leading, spacing:3) {
                Text("批次").font(.subheadline).foregroundStyle(UniColor.secondary)
                UniChoiceBar("批次", selection:$batch,
                             [(Optional<PilotBatch>.none, "请选择")] + PilotBatch.allCases.map { (Optional($0), $0.rawValue) })
            }
            UniSelectionField("渠道", selection:$channel,
                              [(Optional<PilotChannel>.none, "请选择")] + PilotChannel.allCases.map { (Optional($0), $0.rawValue) })
            UniCounter("本机最多保留", unit: "天", value: $days, in: 1...30)
            Text("请按获准期限设置。不填真实身份、手机号或学号。如果没有随机编号，请保持关闭。")
                .uniFont(13).foregroundStyle(UniColor.secondary)
        }
        Section {
            Toggle("我已了解并自愿同意本机记录", isOn: $agreed)
            Button("开始记录") { enroll() }
                .disabled(!agreed || !PilotJournal.validPerson(person) || channel == nil || batch == nil)
        }
    }

    private func summary(_ value: PilotSession) -> some View {
        Section("已开启 · 仅此设备和账号") {
            LabeledContent("研究编号", value: value.person)
            LabeledContent("批次与渠道", value: "\(value.batch.rawValue) · \(value.channel.rawValue)")
            LabeledContent("停止记录", value: value.expiresAt.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("本机记录", value: "\(value.count) / 1000 条")
            if value.count >= 1_000 {
                Text("已达到本机上限，停止新增。请告知组织者本次记录不完整。").foregroundStyle(UniColor.danger)
            }
        }
    }

    private var walkthrough: some View {
        Section {
            DisclosureGroup("现场走查 · 自愿自述") {
                Text("只在组织者陪同下登记刚发生的动作。使用分配的事项编号，按当前时间记一条。不会改变实际任务，也不代表校方确认。")
                    .uniFont(13).foregroundStyle(UniColor.secondary)
                TextField("事项编号 m_…", text: $subject)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                UniSelectionField("刚才做了什么", selection:$action,
                                  [(Optional<PilotTaskAction>.none, "请选择")] + PilotTaskAction.allCases.map { (Optional($0), $0.label) },
                                  inline:true)
                UniSelectionField("来源", selection:$origin,
                                  [(Optional<PilotOrigin>.none, "请选择")] + PilotOrigin.allCases.map { (Optional($0), $0.label) },
                                  inline:true)
                Button("确认并记下这一次") { observe() }
                    .disabled(action == nil || origin == nil || !PilotJournal.validSubject(subject))
            }
        }
    }

    private var exportSection: some View {
        Section("自行导出") {
            Text("仅含事件编号、研究编号、时间、动作、事项编号和来源。批次及渠道列留空。CSV 是明文，请保存到「我的 iPhone」，勿选云盘或公开发送。")
                .uniFont(13).foregroundStyle(UniColor.secondary)
            if let preview {
                ScrollView([.horizontal, .vertical]) {
                    Text(verbatim: preview.contents).uniFont(13).monospaced().fixedSize()
                }
                .frame(height: 185)
                Button("保存预览中的 events.csv") { prepareExport() }
                Button("关闭预览") { clearPreview() }
            } else {
                Button("预览全部记录") { prepareExport() }
            }
        }
    }

    private var withdrawal: some View {
        Section {
            Button("撤回同意并清除本机记录", role: .destructive) { withdrawing = true }
        } footer: {
            Text("删除本机试点记录不会改变账号或真实任务。已导出的文件请自行删除，已交出的副本请联系组织者删除。")
        }
    }

    private func clearPreview() { exporting = false; preview = nil }

    private func reload() {
        defer { loading = false }
        do {
            session = try PilotJournal.shared.session(owner: owner)
            unreadable = false
        } catch {
            session = nil
            unreadable = true
        }
        if session == nil { clearPreview(); subject = ""; action = nil; origin = nil }
    }

    private func enroll() {
        guard let batch, let channel else { return }
        do {
            try PilotJournal.shared.start(owner: owner, person: person, batch: batch, channel: channel,
                                          consent: agreed, days: days)
            self.batch = nil; self.channel = nil; person = ""; agreed = false
        } catch { message = "未能开始记录，请核对编号和设备存储状态。" }
        reload()
    }

    private func observe() {
        guard let action, let origin else { return }
        do {
            try PilotJournal.shared.observe(action, subject: subject, origin: origin, owner: owner)
            self.action = nil; self.origin = nil
            message = "已在本机记下「\(action.label)」。"
        } catch { message = "未能记录，请检查事项编号、记录期限和本机空间。" }
        clearPreview()
        reload()
    }

    private func prepareExport() {
        reload()
        guard let session else { return }
        do {
            let csv = try PilotJournal.shared.preview(owner: owner)
            if let preview, preview.contents == csv, preview.expiresAt == session.expiresAt {
                exporting = true
            } else {
                if preview != nil { message = "记录已变化，请重新查看后再保存。" }
                preview = PilotCSV(contents: csv, expiresAt: session.expiresAt)
            }
        } catch {
            clearPreview()
            message = "无法预览记录，请重新进入后再试。"
        }
    }

    private func withdraw() {
        clearPreview()
        do {
            try PilotJournal.shared.withdraw(owner: owner)
            message = "已清除本机记录。请同步删除此前导出的副本。"
        } catch { message = "删除未完成，请解锁设备后再试。" }
        reload()
    }
}

private extension PilotTaskAction {
    var label: String {
        switch self {
        case .open: return "打开适配主线详情"
        case .source: return "查看原文"
        case .done: return "自报完成"
        case .undo: return "撤回完成"
        }
    }
}

private extension PilotOrigin {
    var label: String {
        switch self {
        case .active: return "主动使用"
        case .reminder: return "点击提醒"
        case .staff: return "人工督促"
        case .required: return "强制要求"
        }
    }
}

private struct PilotCSV: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let contents: String
    let expiresAt: Date

    init(contents: String, expiresAt: Date) {
        self.contents = contents
        self.expiresAt = expiresAt
    }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        guard Date() < expiresAt else { throw CocoaError(.fileWriteNoPermission) }
        return FileWrapper(regularFileWithContents: Data(contents.utf8))
    }
}
