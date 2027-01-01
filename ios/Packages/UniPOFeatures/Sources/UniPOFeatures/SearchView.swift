import SwiftUI
import UniPOCore
import UniPOUI

/// 指南问句在设备上解析。网络搜索需要主动提交。
struct SearchView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case all, posts, users, guides
        var id: String { rawValue }
        var title: String {
            switch self { case .all:return "综合"; case .posts:return "帖子"; case .users:return "同学"; case .guides:return "服务" }
        }
        var prompt: String {
            switch self {
            case .all: return "搜索校园"
            case .posts: return "搜索标题或正文"
            case .users: return "搜昵称或 UID"
            case .guides: return "搜工具、指南和服务"
            }
        }
    }

    @Environment(AuthStore.self) private var auth
    let initialScope: Scope

    private let pushed: Bool

    init(initialScope: Scope = .all, pushed: Bool = false) {
        self.initialScope = initialScope
        self.pushed = pushed
    }

    var body: some View {
        let owner = searchOwner(auth)
        let page = ScopedCampusSearch(initialScope: initialScope, owner: owner, pushed: pushed).id(owner)
        if pushed {
            page.toolbar(.visible, for: .navigationBar)
        } else {
            NavigationStack { page }
        }
    }
}

@MainActor private func searchOwner(_ auth: AuthStore) -> String {
    "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
}

extension View {
    func campusSearchLayer(isPresented: Binding<Bool>, trailingCenter: CGFloat) -> some View {
        modifier(CampusSearchLayer(open: isPresented, trailingCenter: trailingCenter))
    }
}

private struct CampusSearchActive: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var campusSearchActive: Bool {
        get { self[CampusSearchActive.self] }
        set { self[CampusSearchActive.self] = newValue }
    }
}

/// Keep the original feed, board selection and scroll position alive. This
/// stack is local to search results so that a result still pushes normally.
private struct CampusSearchLayer: ViewModifier {
    @Binding var open: Bool
    let trailingCenter: CGFloat
    @Environment(AuthStore.self) private var auth

    func body(content: Content) -> some View {
        let owner = searchOwner(auth)
        content
            .environment(\.campusSearchActive, open)
            .allowsHitTesting(!open)
            .accessibilityHidden(open)
            .overlay {
                if open {
                    NavigationStack {
                        ScopedCampusSearch(initialScope: .all, owner: owner, pushed: true,
                                           trailingCenter: trailingCenter, inlineClose: { open = false })
                            .id(owner)
                            .toolbar(.hidden, for: .navigationBar)
                            .toolbar(.hidden, for: .tabBar)
                            .accessibilityAction(.escape) { open = false }
                    }
                    .transition(.identity)
                }
            }
            .onChange(of: owner) { _, _ in open = false }
    }
}

private struct ScopedCampusSearch: View {
    typealias Scope = SearchView.Scope
    let owner: String
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var fieldFocused: Bool

    @State private var text = ""
    @State private var scope: Scope
    @State private var book = StudyBook()
    @State private var poQuery = ""
    @State private var openedService: CampusDestination?
    @State private var submittedScope: Scope?
    @State private var prepared = false
    @State private var recent: [CampusSearchRecord] = []
    @State private var historyIssue: String?
    @Environment(\.scenePhase) private var phase

    private let pushed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduced
    private let inlineClose: (() -> Void)?
    private let trailingCenter: CGFloat
    @State private var revealed = false
    @State private var closing = false
    private var expanded: Bool { inlineClose == nil || revealed }

    init(initialScope: Scope, owner: String, pushed: Bool,
         trailingCenter: CGFloat = 0, inlineClose: (() -> Void)? = nil) {
        self.pushed = pushed
        self.inlineClose = inlineClose
        self.trailingCenter = trailingCenter
        _scope = State(initialValue: initialScope)
        self.owner = owner
    }
    /// 已提交的搜索词；结果都对应它，而不是输入框里正在改的内容。
    @State private var submitted = ""
    @State private var posts: [PostView] = []
    @State private var cursor: String?
    @State private var hasMore = false
    @State private var users: [FollowUserView] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var generation = 0
    @State private var openedPost: PostView?
    @State private var busyUID: String?

    var body: some View {
        VStack(spacing: 12) {
            if inlineClose != nil {
                HStack(spacing: 4) {
                    searchField
                        // Trailing margin + close control + gap + half lens.
                        .uniSearchReveal(open: revealed, originInset: trailingCenter - (10 + 44 + 4 + 22))
                    Button(action: closeSearch) {
                        UniBarGlyph(.close).foregroundStyle(UniColor.ink)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton()).accessibilityLabel("关闭搜索")
                    .accessibilityIdentifier("campus.search.close")
                    .opacity(revealed ? 1 : 0)
                }
                .padding(.leading, 16).padding(.trailing, 10)
                .accessibilityAction(.escape, closeSearch)
            } else {
                searchField.padding(.horizontal, 18)
            }
            if !input.isEmpty { scopeOptions }
            results.opacity(expanded ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, inlineClose == nil ? 8 : 2)
        .background(UniColor.paper.opacity(expanded ? 1 : 0).ignoresSafeArea())
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !pushed {
                UniTopItem(placement: .topBarLeading) { UniBarButton(.close) { dismiss() } }
            }
        }
        .onAppear {
            guard owner == searchOwner(auth), !prepared else { return }
            prepared = true
            if inlineClose != nil { withAnimation(reduced ? nil : UniMotion.expand) { revealed = true } }
            fieldFocused = true
        }
        .task(id: phase) {
            guard phase == .active else {
                if phase == .background { recent = []; historyIssue = nil }
                return
            }
            readHistory()
        }
        .task(id: confirmed && (scope == .guides || scope == .all)) {
            guard confirmed, scope == .guides || scope == .all else { return }
            await book.load(auth)
        }
        .onChange(of:text) { _, current in
            if current.trimmingCharacters(in:.whitespacesAndNewlines) != submitted { clearResults() }
        }
        .onCampusBlock(auth) { change in
            if change.blocked && openedPost?.author.uid == change.uid { openedPost = nil }
            clearResults()
        }
        .campusPage($openedService)
        .postPage($openedPost)
    }

    private func closeSearch() {
        guard let inlineClose else { dismiss(); return }
        guard !closing else { return }
        closing = true
        fieldFocused = false
        withAnimation(reduced ? nil : UniMotion.fold) { revealed = false } completion: { inlineClose() }
    }

    private var space: PrivateNotebook.Space? {
        guard owner == searchOwner(auth), auth.isAuthenticated, !auth.isSessionRecoveryPending,
              let user = auth.profile, user.id > 0, let school = user.schoolId, school > 0 else { return nil }
        return .init(owner: user.id, school: school)
    }

    private func readHistory() {
        guard let space else { return }
        do {
            recent = try CampusSearchRecord.recent(in: space)
            historyIssue = nil
        } catch { recent = []; historyIssue = "暂时无法读取搜索记录" }
    }

    private func editHistory(_ change: ([CampusSearchRecord]) -> [CampusSearchRecord]) {
        guard owner == searchOwner(auth), phase == .active else { return }
        guard let space else { recent = change(recent); return }
        do {
            recent = try CampusSearchRecord.update(in: space, change)
            historyIssue = nil
        } catch { historyIssue = "搜索记录未能保存，请稍后重试" }
    }

    private func clearHistory() {
        guard owner == searchOwner(auth), phase == .active else { return }
        do {
            if let space { try PrivateNotebook.shared.erase(space: space, shelf: .campusSearch) }
            recent = []
            historyIssue = nil
        } catch { historyIssue = "清空失败，请稍后重试" }
    }

    @ViewBuilder private var scopeOptions: some View {
            if typeSize.isAccessibilitySize {
                StripPicker(labels: Scope.allCases.map(\.title), selected: scope.title) { selected in
                    if let next = Scope.allCases.first(where: { $0.title == selected }) { switchScope(next) }
                }
            } else {
                UniChoiceBar("范围", selection: Binding(get: { scope }, set: switchScope), values: Scope.allCases) { $0.title }
                .padding(.horizontal, 18)
            }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            if inlineClose == nil && !typeSize.isAccessibilitySize {
                CampusSearchGlyph().frame(width: 20, height: 20)
            }
            TextField(typeSize.isAccessibilitySize ? "搜索" : scope.prompt, text: $text)
                .accessibilityLabel(scope.prompt)
                .accessibilityIdentifier("campus.search.text")
                .uniFont(15)
                .focused($fieldFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { submit(text) }
            if !text.isEmpty {
                Button { text = "" } label: {
                    UniBarGlyph(.clear).foregroundStyle(UniColor.tertiary)
                        .frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空")
                Button { submit(text) } label: {
                    if typeSize.isAccessibilitySize {
                        Image(systemName: "arrow.right").accessibilityLabel("搜索")
                    } else {
                        Text("搜索").font(.subheadline.weight(.semibold))
                    }
                }
                .fixedSize().frame(minWidth: 44, minHeight: 44)
                .disabled(input.isEmpty)
            }
        }
        .padding(.leading, inlineClose == nil ? 14 : 44)
        .padding(.trailing, 10)
        .frame(minHeight: 44)
        .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous)
            .stroke(UniColor.mist, lineWidth: 1))
    }

    @ViewBuilder
    private var results: some View {
        if !confirmed {
            if phase == .active && owner == searchOwner(auth) {
                CampusSearchLanding(recent: recent, issue: historyIssue, submit: { item in
                    guard let next = Scope(rawValue: item.scope) else { return }
                    scope = next
                    submit(item.text)
                }, remove: { item in
                    editHistory { $0.filter { $0.id != item.id } }
                }, clear: clearHistory)
            }
        } else if scope == .users && !auth.isAuthenticated {
            VStack(spacing: 12) {
                UniEmptyState(icon: "person.crop.circle.badge.questionmark", title: "登录后可以搜索同学")
                Button("去登录", action: signIn)
                .buttonStyle(UniPrimaryButtonStyle())
                .padding(.horizontal, 60)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        } else if scope == .guides || scope == .all {
            discoveryResults
        } else if CampusSearchRules.fullText(submitted) == nil {
            UniEmptyState(icon: "text.magnifyingglass", title: "请输入 2 至 40 个字",
                          message: scope == .users ? "可以用昵称或 UID 找同学" : "只搜索标题和正文")
                .frame(maxHeight: .infinity, alignment: .top)
        } else if isLoading && posts.isEmpty && users.isEmpty {
            UniLoadingState("正在搜索…").frame(maxHeight: .infinity, alignment: .top)
        } else if let errorMessage, posts.isEmpty && users.isEmpty {
            UniErrorState(errorMessage) { submit(submitted) }
                .frame(maxHeight: .infinity, alignment: .top)
        } else if scope == .posts {
            VStack(spacing: 8) {
                postResults
            }
        } else {
            userResults
        }
    }

    private var input: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var confirmed: Bool {
        owner == searchOwner(auth) && submittedScope == scope && !submitted.isEmpty && submitted == input
    }

    private func subject(_ text: String, question: GuideQuestion) -> String? {
        let topic = question.topics.first.flatMap { book.guide($0)?.bulletinQuery }
        return CampusSearchRules.publicTerm(text, question: question, subject: topic)
    }

    private var discoveryResults: some View {
        UniDirectory {
            let question = GuideQuestion(submitted)
            let matches = CampusSearchMatches(submitted)
            GuideSearchSection(book: book, text: submitted, expanded: scope == .guides, showEmpty: matches.empty)
            CampusSearchMatchesSection(matches: matches, expanded: scope == .guides,
                                       more: { scope = .guides; submit(input) }, open: open)
            if scope == .all {
                if !poQuery.isEmpty {
                    relatedPosts
                } else if let term = subject(submitted, question: question) {
                    if CampusSearchRules.fullText(term) != nil {
                        Button("查找「\(term)」相关 PO") { submit(submitted) }
                    } else {
                        Text("查 PO 标题或正文需要 2 至 40 个字")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if question.hasAnswer && CampusSearchRules.fullText(submitted) != nil {
                    Button("在 PO 中搜索完整问句") { scope = .posts; submit(input) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .tint(studyGreen)
    }

    private var relatedPosts: some View {
        Section(poQuery == submitted ? "相关 PO" : "同学的 PO · " + poQuery) {
            postRows
            if let errorMessage {
                Button(errorMessage + " · 重试") {
                    if posts.isEmpty { submit(submitted) }
                    else { nextPage() }
                }
            } else if isLoading {
                UniBusy()
            } else if posts.isEmpty {
                Text("暂时没有相关 PO").foregroundStyle(.secondary)
            }
        }
    }

    private var postRows: some View {
        ForEach(posts) { post in
            Button { openedPost = post } label: { CompactPostRow(post: post) }
                .buttonStyle(.plain)
                .onAppear {
                    if post.id == posts.last?.id && hasMore { nextPage() }
                }
        }
    }

    private func open(_ route: CampusDestination) {
        guard owner == searchOwner(auth) else { return }
        fieldFocused = false
        switch route {
        case .tools, .link, .wall, .letters, .activities, .scanner:
            openedService = route
        default:
            if auth.isAuthenticated { openedService = route }
            else { signIn() }
        }
    }

    private func signIn() {
        closeSearch()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if owner == searchOwner(auth) && !auth.isAuthenticated { auth.requireLogin() }
        }
    }

    private func switchScope(_ next: Scope) {
        guard next != scope else { return }
        clearResults()
        scope = next
        fieldFocused = next == .users || next == .posts
    }

    private func clearResults() {
        generation += 1
        submitted=""
        submittedScope=nil
        busyUID=nil
        poQuery=""
        isLoading=false
        errorMessage=nil
        posts=[]
        users=[]
        hasMore=false
        cursor=nil
    }

    @ViewBuilder
    private var postResults: some View {
        if posts.isEmpty {
            UniEmptyState(icon: "text.magnifyingglass", title: "没有找到相关帖子", message: "换个说法试试")
                .frame(maxHeight: .infinity, alignment: .top)
        } else {
            List {
                postRows.listRowBackground(Color.clear)
                if let errorMessage {
                    Button("加载失败，点此重试") { nextPage() }
                        .uniFont(13, weight: .semibold)
                        .foregroundStyle(UniColor.blue)
                        .listRowBackground(Color.clear)
                        .accessibilityHint(errorMessage)
                } else if isLoading {
                    UniBusy().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    @ViewBuilder
    private var userResults: some View {
        if users.isEmpty {
            UniEmptyState(icon: "person.2.slash", title: "没有找到这位同学", message: "昵称至少两个字，或者输入完整 UID")
                .frame(maxHeight: .infinity, alignment: .top)
        } else {
            List {
                if let errorMessage {
                    Button(errorMessage + " · 刷新结果") { submit(submitted) }.foregroundStyle(UniColor.blue)
                }
                ForEach(users) { user in
                    FollowUserRow(user: user, isBusy: busyUID == user.publicUid, isDisabled: busyUID != nil) {
                        toggle(user)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func isCurrent(_ token: Int) -> Bool {
        !Task.isCancelled && generation == token && confirmed
    }

    private func submit(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, owner == searchOwner(auth) else { return }
        clearResults()
        fieldFocused = false
        text = value
        submitted = value
        submittedScope = scope
        if let query = CampusSearchRecord(text: value, scope: scope.rawValue) {
            editHistory { query.recording(in: $0) }
        }
        guard scope != .guides, scope != .users || auth.isAuthenticated else { return }

        let term = scope == .all ? subject(value, question: GuideQuestion(value)) : value
        guard let term, let key = CampusSearchRules.fullText(term) else { return }
        if scope != .users { poQuery = key }
        fetch(key: key)
    }

    private func nextPage() {
        guard confirmed, !isLoading, hasMore, let cursor, !poQuery.isEmpty else { return }
        fetch(key: poQuery, after: cursor)
    }

    private func fetch(key: String, after: String? = nil) {
        let token = generation
        isLoading = true
        errorMessage = nil
        Task {
            defer { if isCurrent(token) { isLoading = false } }
            guard isCurrent(token) else { return }
            do {
                if scope == .users {
                    let matches = try await APIClient.shared.searchUsers(query: key)
                    guard isCurrent(token) else { return }
                    users = matches
                } else {
                    let page = try await APIClient.shared.searchPosts(query: key, cursor: after)
                    guard isCurrent(token) else { return }
                    var seen = Set(posts.map(\.id))
                    posts += page.items.filter { seen.insert($0.id).inserted }
                    cursor = page.nextCursor
                    hasMore = page.hasMore && cursor != nil && cursor != after
                }
            } catch {
                guard isCurrent(token) else { return }
                errorMessage = (error as? LocalizedError)?.errorDescription ?? "搜索失败，请重试"
            }
        }
    }

    private func toggle(_ user: FollowUserView) {
        guard confirmed, scope == .users, busyUID == nil,
              let key = CampusSearchRules.fullText(submitted) else { return }
        let token = generation
        busyUID = user.publicUid
        errorMessage = nil
        Task {
            defer { if isCurrent(token) { busyUID = nil } }
            guard isCurrent(token) else { return }
            do {
                try await APIClient.shared.setFollowing(uid: user.publicUid, following: !user.following)
                guard owner == searchOwner(auth) else { return }
                NotificationCenter.default.post(name: .unipoRelationshipsChanged, object: nil)
                guard isCurrent(token) else { return }
                let updated = try await APIClient.shared.searchUsers(query: key)
                if isCurrent(token) { users = updated }
            } catch {
                guard isCurrent(token) else { return }
                errorMessage = (error as? LocalizedError)?.errorDescription ?? "操作失败，请重试"
            }
        }
    }
}
