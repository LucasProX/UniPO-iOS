import SwiftUI
import UniPOCore
import UniPOUI

/// F12：发帖时自己选关联。活动按「参加过 → 报名了 → 本校近期」排，任务按当前学期优先。
/// 服务端只接受本校、未取消的活动，这里也不列已取消的。
struct PostLinkPicker: View {
    enum Kind { case activity, task }
    let kind: Kind
    let onPick: (PostLink) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(AuthStore.self) private var auth

    private struct Selection: Equatable {
        let owner: String
        let kind: Kind
        let query: ActivityFilters
        let active: Bool
    }

    @State private var text = ""
    @State private var catalog = ActivityLinkCatalog()
    @State private var stages: [AchievementStageView] = []
    @State private var currentStageCode: String?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loaded: Selection?
    @State private var generation = UUID()
    @State private var loadingArea: ActivityLinkCatalog.Area?
    private struct PageIssue {
        let area: ActivityLinkCatalog.Area
        let message: String
        let needsRefresh: Bool
    }
    @State private var pageProblem: PageIssue?

    private var owner: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    private var scope: Selection {
        Selection(owner: owner, kind: kind, query: ActivityFilters(kind == .activity ? text : ""),
                  active: phase == .active && auth.isAuthenticated)
    }

    var body: some View {
        VStack(spacing: 8) {
            PostCardSearch(prompt: kind == .activity ? "搜索活动、主办方或地点" : "搜索任务或学期", text: $text)
            if loaded == scope && scope.active { list }
            else { UniBusy("正在查找…").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: scope) { [snapshot = scope] in
            guard snapshot.active, snapshot == scope, !Task.isCancelled else { return }
            clear()
            if snapshot.query.isFiltering {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            }
            guard snapshot == scope, !Task.isCancelled else { return }
            await load(snapshot)
        }
        .onDisappear { clear() }
        .onChange(of: phase) { _, value in
            if value != .active { clear() }
            if value == .background { text = "" }
        }
    }

    private var list: some View {
        List {
            if isLoading {
                UniLoadingState("正在加载…")
            } else if let problem = scope.query.problem {
                UniEmptyState(icon: "magnifyingglass", title: problem, actionTitle: "清空关键词") { text = "" }
            } else if let errorMessage {
                UniErrorState(errorMessage) { Task { await load(scope) } }
            } else if kind == .activity {
                activities
            } else {
                tasks
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load(scope) }
    }

    @ViewBuilder
    private var activities: some View {
        let sections = catalog.sections
        if sections.isEmpty {
            if scope.query.isFiltering {
                UniEmptyState(icon: "magnifyingglass", title: "没有找到相关活动", actionTitle: "清空关键词") { text = "" }
            } else {
                UniEmptyState(icon: "flag.2.crossed", title: "本校暂时没有可关联的活动")
            }
        }
        ForEach(sections) { section in
            Section(section.id.rawValue) {
                ForEach(section.items) { activity in
                    row(activity.title, subtitle: "\(activity.organizerName) · \(ActivityTime.short(activity.startsAt))") {
                        onPick(.activity(PostLinkRef(id: activity.id, title: activity.title)))
                    }
                }
                if let cursor = section.cursor {
                    if loadingArea == section.id { UniBusy() }
                    else if let issue = pageProblem, issue.area == section.id {
                        UniErrorState(issue.message, retryTitle: issue.needsRefresh ? "从头刷新" : "重试本页") {
                            Task {
                                if issue.needsRefresh { await load(scope) }
                                else { await more(section.id, cursor: cursor) }
                            }
                        }.disabled(loadingArea != nil)
                    } else {
                        Button("继续查看 · " + section.id.rawValue) {
                            Task { await more(section.id, cursor: cursor) }
                        }.disabled(loadingArea != nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var tasks: some View {
        let visible = orderedStages
        if visible.isEmpty {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                UniEmptyState(icon: "checklist", title: "暂无可关联的主线任务")
            } else {
                UniEmptyState(icon: "magnifyingglass", title: "没有找到相关任务", actionTitle: "清空关键词") { text = "" }
            }
        }
        ForEach(visible) { stage in
            Section(stage.code == currentStageCode ? "\(stage.title) · 当前" : stage.title) {
                ForEach(filteredTasks(stage)) { task in
                    row(task.title, subtitle: task.completed ? "已完成" : nil) {
                        onPick(.task(PostLinkRef(id: task.id, title: task.title)))
                    }
                }
            }
        }
    }

    private func filteredTasks(_ stage: AchievementStageView) -> [AchievementTaskView] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty || stage.title.localizedCaseInsensitiveContains(query) { return stage.tasks }
        return stage.tasks.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private var orderedStages: [AchievementStageView] {
        stages.filter { !filteredTasks($0).isEmpty }
            .sorted { ($0.code == currentStageCode ? 0 : 1, $0.order) < ($1.code == currentStageCode ? 0 : 1, $1.order) }
    }

    private func row(_ title: String, subtitle: String?, action: @escaping () -> Void) -> some View {
        let expected = generation
        return Button {
            guard expected == generation, scope.active, loaded == scope, !isLoading else { return }
            action()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(size.isAccessibilitySize ? nil : 2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(UniColor.surface)
    }

    private func clear() {
        generation = UUID()
        loaded = nil
        isLoading = false
        errorMessage = nil
        pageProblem = nil
        loadingArea = nil
        catalog = ActivityLinkCatalog()
        stages = []
        currentStageCode = nil
    }

    private func load(_ snapshot: Selection) async {
        guard snapshot.active, snapshot == scope, !Task.isCancelled, !isLoading else { return }
        clear()
        let token = generation
        loaded = snapshot
        isLoading = true
        defer { if token == generation { isLoading = false } }
        do {
            if snapshot.kind == .activity {
                if let problem = snapshot.query.problem { throw ToolIssue(problem) }
                async let attended = APIClient.shared.activityLinkPage(.attended, query: snapshot.query)
                async let registered = APIClient.shared.activityLinkPage(.registered, query: snapshot.query)
                async let school = APIClient.shared.activityLinkPage(.school, query: snapshot.query)
                let pages = try await (attended, registered, school)
                guard token == generation, snapshot == scope, !Task.isCancelled else { return }
                var fresh = ActivityLinkCatalog()
                try fresh.apply(pages.0, for: .attended)
                try fresh.apply(pages.1, for: .registered)
                try fresh.apply(pages.2, for: .school)
                catalog = fresh
            } else {
                let achievement = try await APIClient.shared.achievements()
                guard token == generation, snapshot == scope, !Task.isCancelled else { return }
                stages = achievement.stages
                currentStageCode = achievement.currentStageCode
            }
        } catch {
            guard token == generation, snapshot == scope, !Task.isCancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败"
        }
    }

    private func more(_ area: ActivityLinkCatalog.Area, cursor: String) async {
        let snapshot = scope
        guard loaded == snapshot, snapshot.active, snapshot.kind == .activity,
              !isLoading, loadingArea == nil, !Task.isCancelled, cursor == catalog.cursor(area) else { return }
        let token = generation
        pageProblem = nil
        loadingArea = area
        defer { if token == generation { loadingArea = nil } }
        do {
            let result = try await APIClient.shared.activityLinkPage(area, query: snapshot.query, cursor: cursor)
            guard token == generation, snapshot == scope, !Task.isCancelled else { return }
            try catalog.apply(result, for: area, after: cursor)
        } catch {
            if token == generation, snapshot == scope, !Task.isCancelled {
                pageProblem = PageIssue(area: area, message: error.localizedDescription, needsRefresh: error is ToolIssue)
            }
        }
    }
}
