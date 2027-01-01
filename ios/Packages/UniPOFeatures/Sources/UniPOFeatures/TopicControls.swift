import SwiftUI
import UniPOCore
import UniPOUI

@MainActor @Observable
private final class TopicControl {
    var value: TopicPreferences?
    var saving = false
    var problem: String?
    private var generation = UUID()

    func refresh(_ auth: AuthStore) async {
        value = nil
        problem = nil
        guard auth.isAuthenticated else { return }
        let request = UUID()
        generation = request
        let viewer = auth.authenticationRevision
        do {
            let data = try await APIClient.shared.topicPreferences()
            if !Task.isCancelled && generation == request && viewer == auth.authenticationRevision { value = data }
        } catch {
            if !Task.isCancelled && generation == request && viewer == auth.authenticationRevision {
                problem = error.localizedDescription
            }
        }
    }
    func change(_ auth: AuthStore, tag: String, to preference: String) async {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        guard !saving else { return }
        let viewer = auth.authenticationRevision
        let request = UUID()
        generation = request
        problem = nil
        saving = true
        defer { saving = false }
        do {
            let data = try await APIClient.shared.preferTopic(tag, choice: preference)
            guard viewer == auth.authenticationRevision, generation == request else { return }
            value = data
            NotificationCenter.default.post(name: .unipoTopicPreferences, object: data)
        } catch {
            if generation == request && viewer == auth.authenticationRevision { problem = error.localizedDescription }
        }
    }
}

struct TopicControls: View {
    @Environment(AuthStore.self) private var auth
    let tag: String
    @State private var model = TopicControl()
    private var status: String? { model.value?.preference(tag) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    Task { await model.change(auth, tag: tag, to: status == "FOLLOW" ? "CLEAR" : "FOLLOW") }
                } label: {
                    Label(status == "FOLLOW" ? "已关注" : "关注话题",
                          systemImage: status == "FOLLOW" ? "checkmark" : "plus")
                }.buttonStyle(UniAction()).buttonBorderShape(.capsule)
                if auth.isAuthenticated {
                    Button(status == "MUTE" ? "恢复推荐" : "少看此话题") {
                        Task { await model.change(auth, tag: tag, to: status == "MUTE" ? "CLEAR" : "MUTE") }
                    }.foregroundStyle(.secondary).padding(.leading, 5)
                }
                Spacer()
                UniNavigationLink { CampusGate { TopicManager() } } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 38, height: 38)
                }.accessibilityLabel("管理关注和少看")
            }
            .font(.footnote.weight(.semibold))
            .disabled(model.saving || (auth.isAuthenticated && model.value == nil))
            if let problem = model.problem {
                Button(problem + " 重试") { Task { await model.refresh(auth) } }.font(.footnote)
            }
        }
        .task(id: auth.authenticationRevision) { await model.refresh(auth) }
        .onReceive(NotificationCenter.default.publisher(for: .unipoTopicPreferences)) { note in
            if let data = note.object as? TopicPreferences { model.value = data }
        }
    }
}

struct TopicManager: View {
    @Environment(AuthStore.self) private var auth
    @State private var model = TopicControl()
    @State private var text = ""
    private var tag: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "#＃")))
    }
    var body: some View {
        UniEditor {
            Section {
                TextField("输入话题，如 四六级", text: $text)
                HStack {
                    Button("关注") { apply("FOLLOW") }
                    Spacer()
                    Button("少看") { apply("MUTE") }
                }.buttonStyle(.borderless).disabled(tag.isEmpty || tag.utf16.count > 20 || model.saving)
            } footer: {
                Text("关注后，会在首页「关注」看到这个话题。少看仅影响推荐，不会隐藏校方公告。每类最多 30 个。")
            }
            if let warning = model.problem {
                Button(warning + " 重新加载") { Task { await model.refresh(auth) } }
            }
            if let current = model.value {
                topicSection(current.following, name: "正在关注", remove: "取消关注")
                topicSection(current.muted, name: "少看", remove: "恢复推荐")
            } else if model.problem == nil { UniBusy() }
        }.navigationTitle("话题偏好").navigationBarTitleDisplayMode(.inline)
        .task(id: auth.authenticationRevision) { text = ""; await model.refresh(auth) }
        .onReceive(NotificationCenter.default.publisher(for: .unipoTopicPreferences)) { note in
            if let data = note.object as? TopicPreferences { model.value = data }
        }
        .refreshable { await model.refresh(auth) }
    }
    private func topicSection(_ values: [String], name: String, remove: String) -> some View {
        Section("\(name) · \(values.count)") {
            if values.isEmpty { Text("暂无话题").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(values, id: \.self) { topic in
                HStack {
                    UniNavigationLink { TagPostsView(tag: topic) } label: { Text("#" + topic) }
                    Button(remove) {
                        Task { await model.change(auth, tag: topic, to: "CLEAR") }
                    }.buttonStyle(.borderless).font(.footnote).disabled(model.saving)
                }
            }
        }
    }
    private func apply(_ choice: String) {
        let current = tag
        Task {
            await model.change(auth, tag: current, to: choice)
            if model.problem == nil && tag == current { text = "" }
        }
    }
}
