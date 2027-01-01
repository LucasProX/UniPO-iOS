import SwiftUI
import UniPOCore
import UniPOUI

struct CampusAttachmentPicker: View {
    let currentID: Int64?
    let pick: (CampusLink) -> Void
    let chooseLink: (PostLink) -> Void
    var includeTasks = true

    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var target: PostCardTarget = .site(.market)
    private var owner: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                PostCardControls(includeTasks: includeTasks, target: $target)
                choices(for: target, source: owner).id(target)
            }
            .navigationTitle("添加站内卡片").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .onChange(of: owner) { _, _ in dismiss() }
            .onChange(of: includeTasks) { _, allowed in
                if !allowed && !PostCardTarget.choices(includeTasks: false).contains(target) { target = .site(.market) }
            }
            .overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() } }
        }
    }

    @ViewBuilder
    private func choices(for choice: PostCardTarget, source: String) -> some View {
        switch choice {
        case .site(let section):
            SiteCardResults(section: section, currentID: currentID) { link in
                guard choice == target, source == owner, phase == .active, auth.isAuthenticated else { return }
                pick(link)
                dismiss()
            }
        case .activity, .task:
            if includeTasks {
                PostLinkPicker(kind: choice == .activity ? .activity : .task) { value in
                    guard choice == target, source == owner, includeTasks, phase == .active,
                          auth.isAuthenticated else { return }
                    chooseLink(value)
                    dismiss()
                }
            }
        }
    }
}

private struct SiteCardResults: View {
    private struct Selection: Equatable {
        let source: String
        let query: CampusQuery
        let active: Bool
    }
    let section: CardSection
    let currentID: Int64?
    let pick: (CampusLink) -> Void

    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @State private var filter = 0
    @State private var circleID: Int64?
    @State private var name = ""
    @State private var text = ""
    @State private var pages = PostCardPager()
    @State private var loading = false
    @State private var problem: String?
    @State private var retryMore = false
    @State private var last = UUID()
    @State private var loaded: Selection?

    private var scope: Selection {
        let owner = "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
        return Selection(source: "\(owner):\(section.rawValue):\(filter):\(circleID ?? 0)",
                         query: CampusQuery(text), active: phase == .active && auth.isAuthenticated)
    }
    private var selectingCircle: Bool { section.needsCircle && circleID == nil }

    var body: some View {
        VStack(spacing: 8) {
            PostCardSearch(prompt: selectingCircle ? "搜索已加入的兴趣圈" : "搜索" + section.rawValue, text: $text)
            if !section.filters.isEmpty {
                UniChoiceBar("范围", selection: $filter, values: Array(section.filters.indices)) {
                    section.filters[$0]
                }.padding(.horizontal)
            }
            if section.needsCircle && circleID != nil {
                HStack {
                    Button { circleID = nil; name = ""; text = "" } label: {
                        Label { Text(name) } icon: { UniBarGlyph(.back, size: 18) }
                            .lineLimit(1).frame(minHeight: 44)
                    }.accessibilityHint("切换兴趣圈")
                    Spacer()
                    if !size.isAccessibilitySize { Text("仅成员可见").foregroundStyle(.secondary) }
                }.font(.footnote.bold()).padding(.horizontal)
            }
            if loaded == scope && scope.active { results }
            else { UniBusy("正在查找…").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: scope) { [snapshot = scope] in
            guard snapshot.active, snapshot == scope, !Task.isCancelled else { return }
            resetResults()
            if !snapshot.query.text.isEmpty {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            }
            guard snapshot == scope, !Task.isCancelled else { return }
            loaded = snapshot
            await load(more: false)
        }
        .onDisappear { resetResults() }
        .onChange(of: phase) { _, next in
            if next != .active { resetResults() }
            if next == .background { circleID = nil; name = ""; text = "" }
        }
    }

    private var results: some View {
        List {
            ForEach(pages.items) { row in
                Button { select(row) } label: {
                    HStack(spacing: 12) {
                        if !size.isAccessibilitySize, let image = row.image, !image.isEmpty {
                            RemoteImage(url: AppConfig.absoluteURL(image)) { phase in
                                if case .success(let value) = phase { value.resizable().scaledToFill() }
                                else { UniColor.mist }
                            }.frame(width: 43, height: 43).clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.title).font(.subheadline.weight(.semibold)).lineLimit(size.isAccessibilitySize ? nil : 2)
                            Text(row.line).font(.caption).foregroundStyle(.secondary).lineLimit(size.isAccessibilitySize ? nil : 2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: selectingCircle ? "chevron.right" : "plus.circle").foregroundStyle(UniColor.blue)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(loading)
                    .accessibilityHint(selectingCircle ? "进入这个兴趣圈继续选择" : "插入这张卡片")
            }
            if loading { UniBusy().frame(maxWidth: .infinity) }
            else if let issue = queryIssue {
                UniEmptyState(icon: "magnifyingglass", title: issue, actionTitle: "清空关键词") { text = "" }
            } else if let problem {
                UniErrorState(problem, retryTitle: pages.needsRefresh ? "从头刷新" : "重试") {
                    Task { await load(more: retryMore && !pages.needsRefresh) }
                }
            } else if pages.cursor != nil {
                Button("加载更多") { Task { await load(more: true) } }
            } else if pages.items.isEmpty && !scope.query.text.isEmpty {
                UniEmptyState(icon:"magnifyingglass",title:"没有找到相关内容",actionTitle:"清空关键词") { text = "" }
            } else if pages.items.isEmpty {
                UniFeedback(selectingCircle ? "暂无可选择的圈子" : "没有可选的" + section.rawValue,
                                       systemImage: "magnifyingglass")
            }
        }.listStyle(.plain).scrollDismissesKeyboard(.interactively)
            .refreshable { await load(more: false) }
    }

    private var queryIssue: String? {
        switch section {
        case .poll, .cat, .dish, .place: return scope.query.problem
        default: return nil
        }
    }

    private func select(_ row: AttachmentChoice) {
        guard scope.active, loaded == scope, !loading, pages.items.contains(row) else { return }
        if selectingCircle, case .channel(let id) = row.link { circleID = id; name = row.title; text = ""; return }
        guard row.link.attachmentURL != nil else { return }
        pick(row.link)
    }
    private func resetResults() {
        loaded = nil; last = UUID(); loading = false; problem = nil
        retryMore = false
        pages = PostCardPager()
    }
    private func load(more: Bool) async {
        guard loaded == scope, !Task.isCancelled, scope.active, !loading, queryIssue == nil,
              !more || pages.cursor != nil else { return }
        let key = scope
        let requested = more ? pages.cursor : nil
        let token = UUID()
        last = token
        loading = true
        problem = nil
        defer { if last == token { loading = false } }
        do {
            let rows = try await APIClient.shared.choices(section, excluding: currentID, filter: filter, text:key.query.text,
                                                         group: circleID, cursor: requested)
            guard last == token, key == scope, !Task.isCancelled else { return }
            try pages.apply(rows, after: requested)
        } catch {
            if last == token && key == scope && !Task.isCancelled {
                retryMore = more
                problem = error.localizedDescription
            }
        }
    }
}
