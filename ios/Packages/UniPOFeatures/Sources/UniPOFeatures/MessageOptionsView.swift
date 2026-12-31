import SwiftUI
import UniPOCore
import UniPOUI

struct MessageOptionsView: View {
    let onSaved: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var original: MessageOptions?
    @State private var draft: MessageOptions?
    @State private var revision: UInt64?
    @State private var issue: String?
    @State private var saving = false
    @State private var discard = false
    @State private var retry = 0

    private var visible: Bool {
        revision == auth.authenticationRevision && original?.id == auth.profile?.id && original != nil
    }

    private var changed: Bool {
        guard visible, let original, let draft else { return false }
        return !draft.changes(from: original).isEmpty
    }

    var body: some View {
        Group {
            if visible, let original, let binding = Binding<MessageOptions>($draft) {
                MessageOptionsForm(original: original, draft: binding)
                    .disabled(saving)
            } else if let issue {
                UniFeedback {
                    Label("未能读取偏好", systemImage: "exclamationmark.circle")
                } description: {
                    Text(issue)
                } actions: {
                    Button("重试") { retry += 1 }.buttonStyle(UniAction())
                }
                .uniFeedbackPage()
            } else {
                UniBusy("正在读取偏好")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UniColor.paper)
        .navigationTitle("消息与订阅偏好")
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(changed || saving)
        .interactiveDismissDisabled(changed || saving)
        .toolbar {
            if changed || saving {
                UniTopItem(placement: .topBarLeading) {
                    Button("取消") { discard = true }.disabled(saving)
                        .confirmationDialog("放弃未保存的修改？", isPresented: $discard, titleVisibility: .visible) {
                            Button("放弃修改", role: .destructive) { dismiss() }
                            Button("继续编辑", role: .cancel) {}
                        }
                }
            }
            UniTopItem(placement: .topBarTrailing) {
                if saving {
                    UniBusy().accessibilityLabel("正在保存")
                } else {
                    Button("保存") { Task { await save() } }
                        .fontWeight(.semibold).disabled(!changed)
                }
            }
        }
        .alert("偏好未保存", isPresented: Binding(
            get: { visible && issue != nil },
            set: { if !$0 { issue = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(issue ?? "")
        }
        .task(id: "\(auth.authenticationRevision):\(retry)") { await load() }
    }

    @MainActor private func load() async {
        if visible { return }
        let stamp = auth.authenticationRevision
        revision = stamp
        original = nil
        draft = nil
        saving = false
        discard = false
        issue = nil
        guard let id = auth.profile?.id else { dismiss(); return }
        do {
            let options = try await APIClient.shared.messageOptions()
            guard !Task.isCancelled, auth.authenticationRevision == stamp, auth.profile?.id == id else { return }
            guard options.id == id else { issue = "账号资料已更新，请重新读取。"; return }
            original = options
            draft = options
        } catch {
            if !Task.isCancelled, auth.authenticationRevision == stamp { issue = error.localizedDescription }
        }
    }

    @MainActor private func save() async {
        guard !saving, changed, let original, let draft, let revision else { return }
        saving = true
        issue = nil
        defer { if revision == auth.authenticationRevision { saving = false } }
        do {
            let updated = try await auth.saveMessageOptions(draft, from: original, revision: revision)
            guard revision == auth.authenticationRevision, updated.id == auth.profile?.id else { return }
            self.original = updated
            self.draft = updated
            onSaved()
            dismiss()
        } catch {
            if revision == auth.authenticationRevision { issue = "修改仍在，稍后可以再次保存。" }
        }
    }
}

private struct MessageOptionsForm: View {
    let original: MessageOptions
    @Binding var draft: MessageOptions
    @ScaledMetric(relativeTo: .subheadline) private var topicWidth: CGFloat = 98
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var choices: [String] {
        let base = ["课程", "考试", "实习", "升学", "社团", "摄影", "美食", "运动", "校园互助"]
        return base + original.interests.filter { !base.contains($0) }
    }

    var body: some View {
        UniEditor {
            Section("我关心的内容") {
                Toggle("优先看临期信息", isOn: $draft.urgent)
                    .accessibilityIdentifier("message.preferences.urgent")
                Toggle("优先看重要提醒", isOn: $draft.important)
                    .accessibilityIdentifier("message.preferences.important")
                Toggle("优先看同专业消息", isOn: $draft.sameMajor)
                    .accessibilityIdentifier("message.preferences.major")
            }
            Section {
                Toggle("邮件通知", isOn: $draft.email)
                    .accessibilityIdentifier("message.preferences.email")
                UniSelectionField("截止前提醒", selection: $draft.hours,
                                  values: Set([1, 6, 12, 24, 48, original.hours]).sorted(),
                                  inline: true) { "\($0) 小时" }
            } header: {
                Text("提醒偏好")
            } footer: {
                Text("邮件和提前提醒需学校服务支持，系统通知权限单独设置。")
            }
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: min(topicWidth, 180)), spacing: 8)], spacing: 8) {
                    ForEach(choices, id: \.self) { topic in
                        option(topic)
                    }
                }.padding(.vertical, 4)
            } header: {
                HStack(spacing: 8) {
                    Text("关注方向")
                    Spacer(minLength: 4)
                    Text(draft.interests.isEmpty ? "可多选" : "已选 \(draft.interests.count) 项")
                        .font(.footnote.monospacedDigit()).foregroundStyle(UniColor.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func option(_ topic: String) -> some View {
        let selected = draft.interests.contains(topic)
        return Button { draft.toggle(topic) } label: {
            HStack(spacing: 3) {
                if selected { Image(systemName: "checkmark").font(.caption.bold()).accessibilityHidden(true) }
                Text(topic).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 5).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selected ? UniColor.link : UniColor.ink)
            .background(selected ? UniColor.link.opacity(0.10) : UniColor.paper,
                        in: RoundedRectangle(cornerRadius: UniRadius.control,style:.continuous))
            .animation(reduceMotion ? nil : UniMotion.feedback, value: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.97))
        .sensoryFeedback(.selection,trigger:selected)
        .accessibilityLabel(topic)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
