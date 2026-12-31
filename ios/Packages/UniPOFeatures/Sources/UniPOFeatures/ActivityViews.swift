import SwiftUI
import UniPOCore
import UniPOUI

/// 活动与名单共用横向标签，动态字体放大时可以滚动到所选标签。
struct ActivityTabs: View {
    let tabs: [(String, String)]
    @Binding var selection: String
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        // 仅在内容超宽时滚动，避免在短标签栏切换时强制滚动到视口中心。
        ViewThatFits(in: .horizontal) {
            strip.fixedSize(horizontal: true, vertical: false)
            ScrollViewReader { reader in
                ScrollView(.horizontal) { strip }
                    .scrollIndicators(.hidden)
                    .onChange(of: selection, initial: true) { _, next in
                        reader.scrollTo(next)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var strip: some View {
        HStack(spacing: 22) {
            ForEach(tabs, id: \.0) { pair in
                let selected = selection == pair.0
                Button {
                    guard !selected else { return }
                    withAnimation(reduced ? nil : UniMotion.transition) {
                        selection = pair.0
                    }
                } label: {
                    Text(pair.1)
                        .uniFont(16, weight: selected ? .bold : .medium)
                        .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                        .fixedSize()
                        .frame(minWidth: 44, minHeight: 46)
                        .overlay(alignment: .bottom) {
                            if selected {
                                Capsule().fill(UniColor.actionFill).frame(width: 22, height: 3)
                                    .matchedGeometryEffect(id: "activity", in: indicator)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("activity.tab." + pair.0)
                .id(pair.0)
            }
        }
        .padding(.horizontal, 18)
    }
}

struct ActivityCard: View {
    let activity: ActivityView
    var featured = false
    @Environment(\.dynamicTypeSize) private var type

    private var hasImage: Bool { AppConfig.absoluteURL(activity.coverUrl) != nil }
    private var highlight: Color {
        if activity.phase == "CANCELLED" { return UniColor.secondary }
        if activity.isRejected || activity.isDisqualified || activity.checkinRevoked { return UniColor.danger }
        if activity.phase == "ENDED" && !activity.checkedIn { return UniColor.secondary }
        if activity.checkedIn || activity.isRegistered { return UniColor.jade }
        if activity.isPending || activity.isWaitlisted { return UniColor.warmLabel }
        return activity.acceptsApplications ? UniColor.link : UniColor.secondary
    }

    var body: some View {
        Group {
            if featured {
                VStack(alignment: .leading, spacing: 0) {
                    if hasImage {
                        ActivityImage(category: activity.category, source: activity.coverUrl)
                            .aspectRatio(1.96, contentMode: .fit)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 14) {
                            if !hasImage { thumbnail(width: 65, height: 78) }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("近期精选 · \(activity.categoryLabel)")
                                    .uniFont(12, weight: .semibold).foregroundStyle(UniColor.link)
                                if type.isAccessibilitySize { Text(ActivityTime.day(activity.startsAt)).font(.subheadline) }
                                else { title }
                            }
                        }
                        if type.isAccessibilitySize { title }
                        details
                    }
                    .padding(16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UniColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.38), lineWidth: 0.5))
            } else if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        thumbnail(width: 52, height: 63)
                        Text(activity.categoryLabel).font(.subheadline).foregroundStyle(UniColor.secondary)
                    }
                    title
                    details
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    thumbnail(width: 85, height: 108)
                    VStack(alignment: .leading, spacing: 5) {
                        title
                        details
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private func thumbnail(width: CGFloat, height: CGFloat) -> some View {
        ActivityImage(category: activity.category, source: activity.coverUrl)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
    }

    private var title: some View {
        Text(activity.title)
            .uniFont(featured ? 21 : 17, weight: .bold)
            .foregroundStyle(UniColor.ink)
            .lineLimit(type.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(featured && !type.isAccessibilitySize ? ActivityTime.range(activity.startsAt, activity.endsAt)
                 : ActivityTime.hours(activity.startsAt, activity.endsAt))
                .uniFont(13, weight: .semibold).monospacedDigit().foregroundStyle(UniColor.inkSoft)
            Text(activity.location)
                .uniFont(13).foregroundStyle(UniColor.secondary)
                .lineLimit(type.isAccessibilitySize ? nil : 2)
            Label((activity.teamId == nil ? "主办 · " : "学生组织 · ") + activity.organizerName,
                  systemImage: activity.teamId == nil ? "person" : "person.2")
                .uniFont(12).foregroundStyle(UniColor.secondary)
                .lineLimit(type.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal:false,vertical:true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { statuses }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 3) { statuses }
            }
            .uniFont(12, weight: .semibold)
            .padding(.top, 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var statuses: some View {
        Text(activity.signupLabel).foregroundStyle(highlight)
        if activity.phase == "OPEN", !activity.isFull, activity.capacity != nil,
           !activity.isRegistered, !activity.isPending, !activity.isWaitlisted, !activity.isDisqualified, !activity.isRejected {
            Text(activity.seatsLabel).foregroundStyle(UniColor.secondary)
        } else if activity.phase != "CANCELLED", !featured, !type.isAccessibilitySize {
            Text(activity.categoryLabel).foregroundStyle(UniColor.tertiary)
        }
    }
}

// MARK: - 列表

struct ActivityWatch: Equatable {
    let viewer: TeamViewer
    let phase: ScenePhase
    let slot: String
    var filters = ActivityFilters()
}

struct CampusKeywordField: View {
    @Binding var text: String
    let prompt: String
    var sensitive = false
    var identifier: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt,text:$text)
                .focused($focused).submitLabel(.search)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit { focused = false }
                .privacySensitive(sensitive)
                .accessibilityIdentifier(identifier ?? (sensitive ? "activity.roster.keyword" : "activity.keyword"))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("清空搜索")
            }
        }
        .font(.subheadline).padding(.leading,13).padding(.trailing,text.isEmpty ? 12 : 0)
        .frame(minHeight:44)
        .background(UniColor.paper,in:RoundedRectangle(cornerRadius:13,style:.continuous))
    }
}

struct ActivityRecheck: View {
    let problem: String?
    let retry: () -> Void
    var body: some View {
        Group {
            if let problem { UniErrorState(problem, retry: retry) }
            else { UniBusy("正在确认权限") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UniColor.paper)
    }
}

struct ActivityListView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let initialTab: String
    private let team: Int64?
    private let pushed: Bool

    @State private var store: ActivityListStore
    @State private var selectedActivityID: Int64?
    @State private var tab: String
    @State private var loaded: ActivityWatch?
    @State private var text = ""
    @State private var category: ActivityCategory?
    private var filters: ActivityFilters { ActivityFilters(text,category:category).scoped(to:tab) }
    private var watch: ActivityWatch { ActivityWatch(viewer:TeamViewer(auth),phase:phase,slot:tab,filters:filters) }

    init(initialTab: String = "recommend", team: Int64? = nil, pushed: Bool = false) {
        self.team = team
        self.pushed = pushed
        let start = team == nil ? initialTab : "organized"
        self.initialTab = start
        _tab = State(initialValue:start)
        if let team {
            _store = State(initialValue:ActivityListStore(tab:start,fetch:{ _,cursor,filters in
                try await APIClient.shared.teamActivities(team:team,managing:true,cursor:cursor,q:filters.text)
            }))
        } else {
            _store = State(initialValue:ActivityListStore(tab:start))
        }
    }

    private var tabs: [(String, String)] {
        if initialTab == "organized" { return [("organized", "我发布的")] }
        return auth.isAuthenticated
            ? [("recommend", "全部"), ("week", "近 7 天"), ("upcoming", "我报名的"), ("history", "参加过")]
            : [("recommend", "全部"), ("week", "近 7 天")]
    }

    private var searchControls: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment:.leading,spacing:3))
            : AnyLayout(HStackLayout(spacing:12))
        return layout {
            CampusKeywordField(text:$text,prompt:"活动标题、地点或主办方")
            if ActivityFilters.supportsCategory(tab) {
                UniMenu {
                    UniMenuOption("全部类型",systemImage:category == nil ? "checkmark" : "square.grid.2x2") { category = nil }
                        .accessibilityAddTraits(category == nil ? .isSelected : [])
                    ForEach(ActivityCategory.allCases) { entry in
                        UniMenuOption(entry.label,systemImage:category == entry ? "checkmark" : "circle") { category = entry }
                            .accessibilityAddTraits(category == entry ? .isSelected : [])
                    }
                } label: {
                    Label(category?.label ?? "类型",systemImage:category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
                        .fixedSize(horizontal:true,vertical:false).frame(minHeight:44)
                }.accessibilityLabel("筛选活动类型").accessibilityValue(category?.label ?? "全部类型")
                    .accessibilityIdentifier("activity.category")
            }
        }
        .padding(.horizontal,18).padding(.vertical,6)
    }

    @ViewBuilder private var pageEnd: some View {
        if store.isLoadingMore || store.isLoading {
            UniBusy().frame(maxWidth:.infinity).padding()
        } else if let problem = store.errorMessage {
            UniErrorState(problem) { Task { await refresh() } }
        } else if store.hasMore {
            Button("查看更多活动") { Task { await more(watch) } }
                .frame(maxWidth:.infinity,minHeight:48)
        }
    }

    private var listings: some View {
        VStack(spacing: 0) {
            if tabs.count > 1 { ActivityTabs(tabs: tabs, selection: $tab) }
            searchControls
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let problem = filters.problem {
                        UniEmptyState(icon:"magnifyingglass",title:problem,actionTitle:"清空搜索") { text = "" }
                    } else if phase != .active || loaded != watch || store.tab != tab || store.filters != filters ||
                        (store.isLoading && store.items.isEmpty) {
                        UniLoadingState("加载活动…").padding(.top, 80)
                    } else if let error = store.errorMessage, store.items.isEmpty {
                        UniErrorState(error) { Task { await refresh() } }.padding(.top, 50)
                    } else if store.items.isEmpty && !store.hasMore && filters.isFiltering {
                        UniEmptyState(icon:"magnifyingglass",title:"没有符合条件的活动",actionTitle:"清空筛选") {
                            text = ""
                            category = nil
                        }.padding(.top,44)
                    } else if store.items.isEmpty && !store.hasMore {
                        CampusEmptyState(title: emptyText) { FieldIllustration() }.padding(.top, 48)
                    } else {
                        ForEach(ActivityLine.rows(store.items, featureFirst: tab == "recommend" && !filters.isFiltering)) { line in
                            if line.beginsDay {
                                Text(ActivityTime.day(line.event.startsAt))
                                    .uniFont(18, weight: .bold).foregroundStyle(UniColor.ink)
                                    .padding(.top, 19).padding(.bottom, 3)
                                    .accessibilityAddTraits(.isHeader)
                            } else if !line.featured {
                                Divider()
                            }
                            Button { selectedActivityID = line.event.id } label: {
                                ActivityCard(activity: line.event, featured: line.featured)
                                    .padding(.vertical, line.featured ? 8 : 14)
                            }
                            .buttonStyle(TactileButton(scale: 0.982))
                            .onAppear {
                                if line.id == store.items.last?.id, loaded == watch, phase == .active {
                                    let snapshot = watch
                                    Task { await more(snapshot) }
                                }
                            }
                        }
                        pageEnd
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.immediately).id(filters).id(tab)
            .refreshable { await refresh() }
        }
        .background(UniColor.surface)
        .task(id:watch) { [snapshot = watch] in await observe(snapshot) }
        .navigationTitle(team != nil ? "本届组织活动" : initialTab == "organized" ? "我发布的活动" : "校园活动")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedActivityID) { id in
            let initial = loaded == watch ? store.items.first(where: { $0.id == id }) : nil
            ActivityDetailView(activityID: id, initial: initial, showsClose: false) {
                if loaded == watch, phase == .active, team == nil || $0.teamId == team { store.replace($0) }
            }
            .toolbar(.visible, for: .navigationBar)
        }
        .toolbar {
            if !pushed {
                UniTopItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } }
            }
        }
    }

    var body: some View {
        Group {
            if pushed {
                listings.toolbar(.visible, for: .navigationBar)
            } else {
                NavigationStack { listings }
            }
        }
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .onChange(of:TeamViewer(auth)) { _,_ in
            store.clear(); loaded = nil
            text = ""; category = nil
        }
        .onChange(of:phase) { _,next in
            if next != .active { store.clear(); loaded = nil }
            if next == .background { text = "" }
        }
        .onChange(of:tab) { _,value in
            if !ActivityFilters.supportsCategory(value) { category = nil }
        }
    }

    @MainActor private func observe(_ snapshot: ActivityWatch) async {
        guard !Task.isCancelled, snapshot == watch, phase == .active else { return }
        if !auth.isAuthenticated, initialTab == "organized" { dismiss(); return }
        if !tabs.contains(where:{ $0.0 == tab }) { tab = "recommend"; return }
        let returning = loaded == snapshot && store.tab == tab && store.filters == filters
        if !returning {
            loaded = nil
            store.select(tab:tab,filters:filters)
            guard filters.problem == nil else { return }
            if !filters.text.isEmpty {
                do { try await Task.sleep(for:.milliseconds(300)) } catch { return }
            }
        }
        guard !Task.isCancelled, snapshot == watch else { return }
        await refresh(restoring:returning)
    }

    @MainActor private func more(_ snapshot: ActivityWatch) async {
        guard phase == .active, loaded == snapshot, watch == snapshot,
              store.tab == tab, store.filters == filters else { return }
        await store.loadMore()
    }

    @MainActor private func refresh(restoring: Bool = false) async {
        let snapshot = watch
        guard phase == .active, !Task.isCancelled, filters.problem == nil else { return }
        await store.refresh(tab:tab,filters:filters,restoring:restoring)
        if !Task.isCancelled, snapshot == watch { loaded = snapshot }
    }

    private var emptyText: String {
        switch tab {
        case "upcoming": return "还没有报名的活动"
        case "history": return "还没有参加过的活动"
        case "organized": return team == nil ? "还没有发布过活动" : "本届组织还没有发布活动"
        case "week": return "近 7 天暂无活动"
        default: return "暂时没有活动"
        }
    }
}

// MARK: - 详情

struct ActivityDetailView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss
    let activityID: Int64
    /// 作为弹窗根页面时显示「关闭」；在列表里推入时由列表负责关闭。
    var showsClose = true
    var onChange: (ActivityView) -> Void = { _ in }

    @State private var activity: ActivityView?
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var diaryIssue: String?
    @State private var operation: UUID?
    @State private var request: UUID?
    @State private var owner: TeamViewer?
    @State private var verified: ActivityWatch?
    @State private var observing: ActivityWatch?
    private var isWorking: Bool { operation != nil }
    private var watch: ActivityWatch { ActivityWatch(viewer: TeamViewer(auth), phase: phase, slot: String(activityID)) }
    private var current: ActivityView? {
        phase == .active && verified == watch && activity?.id == activityID ? activity : nil
    }
    @State private var confirmCancel = false
    @State private var checkin: CheckinTarget?
    @State private var showOrganizerCode = false
    @State private var showRoster = false
    @State private var showEdit = false
    @State private var showCancelActivity = false
    @State private var cancelReason = ""
    @State private var cancelVersion: Int?
    @State private var viewing: ImageViewerTarget?
    @State private var successes = 0
    private var inlineActions: Bool { type.isAccessibilitySize || vertical == .compact }

    init(activityID: Int64, initial: ActivityView? = nil, showsClose: Bool = true,
         onChange: @escaping (ActivityView) -> Void = { _ in }) {
        self.activityID = activityID
        self.showsClose = showsClose
        self.onChange = onChange
        _activity = State(initialValue: initial)
    }

    var body: some View {
        ScrollView {
            if let activity = current {
                content(activity)
            } else if let loadError, phase == .active, owner == watch.viewer {
                VStack(spacing: 12) {
                    Text(loadError).uniFont(14).foregroundStyle(UniColor.secondary)
                    Button("重新加载") { Task { await load() } }.foregroundStyle(UniColor.blue)
                }
                .padding(.top, 120)
            } else {
                UniLoadingState("加载活动…").padding(.top, 120)
            }
        }
        .background(UniColor.surface)
        .safeAreaInset(edge: .bottom) { if !inlineActions, let activity = current { actionBar(activity) } }
        .sensoryFeedback(.success, trigger: successes)
        .navigationTitle("活动详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsClose {
                UniTopItem(placement: .topBarTrailing) { Button("关闭") { dismiss() }.disabled(isWorking) }
            }
            if let activity = current {
                UniTopItem(placement: .topBarTrailing) {
                    CardTrigger(link: .activity(activity.id), title: activity.title,
                                detail: ActivityTime.range(activity.startsAt, activity.endsAt) + "  " + activity.location)
                }
            }
            if let activity = current, activity.allows(.roster) || activity.canDisplayCheckin {
                UniTopItem(placement: .topBarLeading) {
                    UniMenu {
                        if activity.canDisplayCheckin {
                            UniMenuOption("签到码", systemImage: "qrcode") { showOrganizerCode = true }
                        }
                        if activity.allows(.roster) {
                            UniMenuOption("报名名单", systemImage: "person.2") { showRoster = true }
                        }
                        if activity.canEdit {
                            UniMenuOption("编辑活动", systemImage: "pencil") { showEdit = true }
                        }
                        if activity.canCancel {
                            UniMenuOption("取消活动", systemImage: "xmark.circle", role: .destructive) {
                                cancelReason = ""
                                cancelVersion = activity.version
                                showCancelActivity = true
                            }
                        }
                    } label: {
                        Label("管理", systemImage: "slider.horizontal.3").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("管理活动")
                    .disabled(isWorking)
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
        .task(id: watch) { await observeActivity() }
        .onChange(of:phase) { _,state in
            guard state != .active else { return }
            request = nil
            operation = nil
            verified = nil
            confirmCancel = false
            showCancelActivity = false
            cancelVersion = nil
            cancelReason = ""
        }
        .confirmationDialog((current?.withdrawalLabel ?? "取消报名") + "？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button(current?.withdrawalLabel ?? "取消报名", role: .destructive) { Task { await perform(cancel: true) } }
            Button("再想想", role: .cancel) {}
        } message: {
            Text(current?.isPending == true ? "组织者将不再审核这次申请。" :
                 current?.isRegistered == true ? "名额会让给候补的同学，之后再报名需要重新排队。" : "退出后原候补顺位不会保留。")
        }
        .fullScreenCover(item: $checkin) { [viewer = watch.viewer] target in
            CheckinSheet(target: target) { updated in
                receive(updated, for: viewer)
            }
            .environment(auth)
        }
        .fullScreenCover(isPresented: $showOrganizerCode, onDismiss: { Task { await load() } }) {
            if let activity, activity.canDisplayCheckin { OrganizerCheckinView(activity: activity) }
            else { CampusPageUnavailable("签到码已不可用") }
        }
        .fullScreenCover(isPresented: $showRoster, onDismiss: { Task { await load() } }) {
            if let activity, activity.allows(.roster) { ActivityRosterView(activity: activity) }
            else { CampusPageUnavailable("暂时无法查看报名名单") }
        }
        .fullScreenCover(isPresented: $showEdit) { [viewer = watch.viewer] in
            if let activity, activity.canEdit {
                EditActivityView(activity: activity) { updated in
                    receive(updated, for: viewer)
                }
            } else { CampusPageUnavailable("暂时无法编辑该活动") }
        }
        .fullScreenCover(isPresented: Binding(get: { showCancelActivity && current?.canCancel == true },
                                    set: { if current != nil { showCancelActivity = $0 } })) {
            if let activity = current {
                ActivityReasonSheet(title: "取消活动", subject: activity.title,
                    consequence: "此操作无法恢复，所有报名者会收到通知，已签到同学的奖励保留。",
                    limit: 200, reason: $cancelReason) { reason in
                    let version = cancelVersion
                    Task { await cancelWholeActivity(reason: reason, version: version) }
                }
            } else { CampusPageUnavailable("这项活动已更新") }
        }
        .fullScreenCover(isPresented: Binding(get: { auth.loginRequested }, set: { auth.loginRequested = $0 })) {
            LoginView().environment(auth)
        }
        .fullScreenCover(item: $viewing) { PostImageViewer(urls: $0.urls, index: $0.index) }
    }

    private func content(_ activity: ActivityView) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if activity.phase == "CANCELLED" {
                Label("活动已取消" + (activity.cancelReason.map { "：\($0)" } ?? ""), systemImage: "xmark.octagon.fill")
                    .uniFont(13, weight: .semibold).foregroundStyle(UniColor.danger)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(UniColor.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
            }
            header(activity)
            if let owner = auth.profile?.id, activity.phase != "CANCELLED", activity.phase != "ENDED",
               let start = ActivityTime.parse(activity.startsAt), let end = ActivityTime.parse(activity.endsAt), end > start {
                ActivityDiaryRow(event:activity,owner:owner,start:start,end:end)
            }
            if let diaryIssue { Text(diaryIssue).font(.footnote).foregroundStyle(UniColor.secondary) }
            if activity.isDisqualified, let reason = activity.disqualifiedReason, !reason.isEmpty {
                section("报名资格已取消",reason)
            }
            if inlineActions { actionBar(activity) }
            Divider()
            section("活动介绍", activity.description)
            if let notice = activity.notice, !notice.isEmpty { section("报名须知", notice) }
            if !activity.recentAttendees.isEmpty { attendees(activity) }
            if activity.phase != "CANCELLED" {
                LinkedPostsSection(
                    title: "活动帖子",
                    emptyText: "还没有人发这场活动的帖子，来记录第一篇吧",
                    composeTitle: "发帖",
                    link: .activity(PostLinkRef(id: activity.id, title: activity.title))
                )
            }
        }
        .padding(18)
        .padding(.bottom, 20)
    }

    private func header(_ activity: ActivityView) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let url = activity.coverUrl, AppConfig.absoluteURL(url) != nil {
                Button { viewing = ImageViewerTarget(urls: [url], index: 0) } label: {
                    ActivityImage(category: activity.category, source: url)
                        .aspectRatio(1.84, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: UniRadius.tile, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .frame(width: 34, height: 34).background(.black.opacity(0.48), in: Circle())
                                .padding(10)
                        }
                }
                .accessibilityLabel("查看活动海报原图")
                .buttonStyle(TactileButton(scale: 0.985))
            }
            HStack(alignment: .center, spacing: 14) {
                if AppConfig.absoluteURL(activity.coverUrl) == nil {
                    ActivityArtwork(category: activity.category)
                        .frame(width: 64, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(activity.categoryLabel) · \(activity.phaseLabel)")
                        .uniFont(13, weight: .semibold).foregroundStyle(UniColor.link)
                    if !type.isAccessibilitySize { eventTitle(activity) }
                }
            }
            if type.isAccessibilitySize { eventTitle(activity) }
            VStack(alignment: .leading, spacing: 10) {
                fact("calendar", ActivityTime.range(activity.startsAt, activity.endsAt) + "  北京时间")
                fact("mappin.and.ellipse", activity.location)
                fact("person.2", "面向" + activity.audienceLabel)
                if activity.hasReward {
                    let rewards = [(activity.rewardXp, "经验"), (activity.rewardCoins, "金币")]
                        .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
                    fact("gift", "签到获得 " + rewards.joined(separator: "、"))
                }
            }
            .textSelection(.enabled)
            organizer(activity)
        }
    }

    private func eventTitle(_ activity: ActivityView) -> some View {
        Text(activity.title).uniFont(24, weight: .bold).foregroundStyle(UniColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func fact(_ icon: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(UniColor.tertiary)
                .frame(minWidth: 21).accessibilityHidden(true)
            Text(value).foregroundStyle(UniColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .uniFont(15)
    }

    @ViewBuilder private func organizer(_ event: ActivityView) -> some View {
        if let team = event.teamId, auth.isAuthenticated {
            NavigationLink {
                StudentOrganizationView(organization: StudentOrganization(id: team, name: event.organizerName))
            } label: {
                organizerLabel(event, link: true)
            }
            .buttonStyle(TactileButton(scale: 0.984))
        } else if event.teamId == nil, let person = event.organizer {
            UserProfileLink(uid: person.uid, name: person.nickname) { organizerLabel(event, link: true) }
        } else {
            organizerLabel(event, link: false)
        }
    }

    private func organizerLabel(_ event: ActivityView, link: Bool) -> some View {
        HStack(spacing: 11) {
            if event.teamId != nil {
                Image(systemName: "person.2.fill").foregroundStyle(UniColor.link)
                    .frame(width: 38, height: 38).background(UniColor.link.opacity(0.1), in: Circle())
                    .accessibilityHidden(true)
            } else {
                UniAvatar(url: event.organizer?.avatarUrl, name: event.organizerName, size: 38, shape: .circle)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(event.teamId == nil ? "主办方" : "主办学生组织").uniFont(12).foregroundStyle(UniColor.tertiary)
                Text(event.organizerName).uniFont(15, weight: .semibold).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if link { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(UniColor.tertiary) }
        }
        .padding(13)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).uniFont(16, weight: .bold).foregroundStyle(UniColor.ink)
            Text(text).uniFont(14).foregroundStyle(UniColor.inkSoft).lineSpacing(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func attendees(_ activity: ActivityView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已报名 \(activity.registeredCount) 人").uniFont(16, weight: .bold).foregroundStyle(UniColor.ink)
            HStack(spacing: -8) {
                ForEach(activity.recentAttendees, id: \.uid) { person in
                    UniAvatar(url: person.avatarUrl, name: person.nickname, size: 32, shape: .circle)
                    .overlay(Circle().stroke(UniColor.surface, lineWidth: 2))
                }
            }
        }
    }

    private func actionBar(_ activity: ActivityView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let actionError {
                Text(actionError).uniFont(13, weight: .medium).foregroundStyle(UniColor.danger)
            } else if let hint = hint(activity) {
                Text(hint).uniFont(13).foregroundStyle(UniColor.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    signupFacts(activity).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    signupAction(activity).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 10) {
                    signupFacts(activity)
                    signupAction(activity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .padding(.horizontal, inlineActions ? 13 : 18)
        .background(inlineActions ? UniColor.paper : UniColor.surface,
                    in: RoundedRectangle(cornerRadius: inlineActions ? UniRadius.button : 0, style: .continuous))
        .overlay(alignment: .top) { if !inlineActions { Divider() } }
        .animation(reduced ? nil : UniMotion.change, value: activity.myStatus)
    }

    private func signupFacts(_ activity: ActivityView) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(activity.phase == "OPEN" ? activity.seatsLabel : activity.phaseLabel)
                .uniFont(16, weight: .bold).foregroundStyle(UniColor.ink)
                .contentTransition(reduced ? .identity : .numericText())
            if activity.phase == "OPEN" || activity.phase == "CLOSED" {
                Text("\(ActivityTime.short(activity.signupDeadline)) 截止")
                    .uniFont(12).monospacedDigit().foregroundStyle(UniColor.secondary)
            } else if activity.phase != "CANCELLED" {
                Text("\(activity.registeredCount) 人报名").uniFont(12).foregroundStyle(UniColor.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func signupAction(_ activity: ActivityView) -> some View {
        HStack(spacing: 8) {
            if isWorking {
                UniBusy("提交中").frame(minHeight: 48)
            } else if primaryEnabled(activity) {
                Button {
                    Task { await primaryAction(activity) }
                } label: {
                    Text(primaryTitle(activity)).uniFont(16, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .frame(minWidth: 118, minHeight: 50)
                        .background(UniColor.actionFill, in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
                }
                .buttonStyle(TactileButton(scale: 0.965))
            } else {
                Label(primaryTitle(activity), systemImage: statusSymbol(activity))
                    .uniFont(15, weight: .semibold)
                    .foregroundStyle(statusColor(activity))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if activity.canWithdraw {
                UniMenu {
                    UniMenuOption(activity.withdrawalLabel, systemImage: "minus.circle", role: .destructive) {
                        confirmCancel = true
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.headline).foregroundStyle(UniColor.ink)
                        .frame(width: 44, height: 44)
                        .background(UniColor.mist.opacity(0.7), in: Circle())
                }
                .disabled(isWorking)
                .accessibilityLabel("管理本次报名")
            }
        }
    }

    private func statusSymbol(_ event: ActivityView) -> String {
        if event.isDisqualified || event.isRejected || event.checkinRevoked || event.phase == "CANCELLED" { return "xmark.circle" }
        if event.checkedIn || event.isRegistered { return "checkmark.circle.fill" }
        return event.isWaitlisted || event.isPending ? "clock" : "info.circle"
    }

    private func statusColor(_ event: ActivityView) -> Color {
        if event.phase == "CANCELLED" { return UniColor.secondary }
        if event.isDisqualified || event.isRejected || event.checkinRevoked { return UniColor.danger }
        if event.phase == "ENDED" && !event.checkedIn { return UniColor.secondary }
        if event.checkedIn || event.isRegistered { return UniColor.jade }
        if event.isPending || event.isWaitlisted { return UniColor.warmLabel }
        return UniColor.secondary
    }

    private func primaryTitle(_ activity: ActivityView) -> String {
        if !primaryEnabled(activity) {
            if auth.isAuthenticated && !activity.eligible && activity.phase == "OPEN" &&
                !activity.canWithdraw && !activity.checkedIn && !activity.checkinRevoked &&
                !activity.isDisqualified && !activity.isRejected { return "不在报名范围" }
            return activity.signupLabel
        }
        if !auth.isAuthenticated { return "登录后报名" }
        if activity.isRegistered && activity.checkinOpen { return "去签到" }
        if activity.requireApproval { return "申请报名" }
        return activity.isFull ? "加入候补" : "立即报名"
    }

    private func primaryEnabled(_ activity: ActivityView) -> Bool {
        guard !activity.checkedIn, !activity.checkinRevoked, !activity.isRejected, !activity.isDisqualified,
              !activity.isPending, !activity.isWaitlisted, activity.phase != "CANCELLED" else { return false }
        if !auth.isAuthenticated { return activity.acceptsApplications }
        if activity.isRegistered { return activity.checkinOpen && activity.phase != "ENDED" }
        return activity.acceptsApplications && activity.eligible
    }

    private func hint(_ activity: ActivityView) -> String? {
        if activity.phase == "CANCELLED" || activity.isDisqualified { return nil }
        if activity.checkinRevoked { return "组织者已撤销签到，已发放的签到奖励会扣回" }
        if activity.checkedIn {
            let stamp = activity.checkedInAt.map { ActivityTime.short($0) + " 签到成功" } ?? "已完成现场签到"
            return activity.hasReward ? stamp + "，奖励已发放" : stamp
        }
        if activity.phase == "ENDED" || activity.isRejected { return nil }
        if activity.isWaitlisted { return "有空位时将按候补顺序自动递补" }
        if auth.isAuthenticated, !activity.eligible, !activity.isRegistered, !activity.isWaitlisted,
           activity.phase == "OPEN" {
            return activity.ineligibleReason
        }
        if activity.isFull, activity.requireApproval, activity.phase == "OPEN",
           activity.isPending || activity.myStatus == "NONE" || activity.myStatus == "CANCELLED" {
            return activity.waitlistEnabled ? "申请不占名额，审核通过后可加入候补" : "申请不占名额，名额释放后才可通过"
        }
        if activity.isPending { return "组织者审核后会通知你" }
        if activity.requireApproval, activity.myStatus == "NONE", activity.phase == "OPEN" { return "这个活动需要组织者审核报名" }
        if activity.isRegistered, activity.checkinOpen { return "到现场输入签到码或扫二维码" + (activity.hasReward ? "，签到即得奖励" : "") }
        if activity.isRegistered, activity.phase != "ENDED" { return "开始前 30 分钟开放签到" + (activity.hasReward ? "，奖励随签到发放" : "") }
        return nil
    }

    @MainActor private func primaryAction(_ activity: ActivityView) async {
        guard !isWorking, current == activity, primaryEnabled(activity) else { return }
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        guard !activity.isDisqualified && !activity.isRejected else { return }
        if activity.isRegistered, activity.checkinOpen, !activity.checkedIn {
            checkin = CheckinTarget(activityID: activity.id)
            return
        }
        await perform(cancel: false)
    }

    @MainActor private func cancelWholeActivity(reason: String, version: Int?) async {
        guard current?.canCancel == true, (1...200).contains(reason.utf16.count) else { return }
        guard current?.version == version else { actionError = "活动已更新，请重新确认取消。"; return }
        await change {
            try await APIClient.shared.cancelActivity(id: activityID, reason: reason, version: version)
        }
    }

    @MainActor private func perform(cancel: Bool) async {
        guard let value = current, cancel ? value.canWithdraw : primaryEnabled(value),
              cancel == (value.isRegistered || value.isWaitlisted || value.isPending) else { return }
        await change {
            if cancel { return try await APIClient.shared.cancelActivityRegistration(id: activityID) }
            return try await APIClient.shared.registerActivity(id: activityID)
        }
    }

    @MainActor private func change(_ submit: () async throws -> ActivityView) async {
        guard !isWorking, auth.isAuthenticated, current != nil else { return }
        let viewer = watch.viewer
        let token = UUID()
        request = nil
        operation = token
        actionError = nil
        defer { if operation == token { operation = nil } }
        do {
            let result = try await submit()
            guard operation == token, viewer == watch.viewer, phase == .active, !Task.isCancelled else { return }
            guard result.id == activityID else { throw URLError(.cannotParseResponse) }
            successes += 1
            receive(result, for: viewer)
        } catch {
            guard operation == token, viewer == watch.viewer, phase == .active, !Task.isCancelled else { return }
            operation = nil
            actionError = (error as? LocalizedError)?.errorDescription ?? "操作失败，请重试"
            if teamNeedsReview(error) { verified = nil; closeManagement() }
            await load()
        }
    }

    @MainActor private func closeManagement() {
        showOrganizerCode = false
        showRoster = false
        showEdit = false
        showCancelActivity = false
        cancelReason = ""
        cancelVersion = nil
        confirmCancel = false
        viewing = nil
        checkin = nil
    }

    @MainActor private func receive(_ value: ActivityView, for viewer: TeamViewer) {
        guard viewer == watch.viewer, viewer == owner, value.id == activityID else { return }
        if let prior = activity?.version, (value.version ?? -1) < prior { return }
        let previous = activity.flatMap(CampusAppointment.event)
        do {
            try ActivityDiaryChange.receive(value,auth:auth,viewer:viewer,announce:previous != CampusAppointment.event(value))
            diaryIssue = nil
        } catch { diaryIssue = "活动已更新，本机提醒暂未同步。请在校历中重新核对。" }
        request = nil
        guard phase == .active, observing == watch else { verified = nil; return }
        if !value.canDisplayCheckin { showOrganizerCode = false }
        if !value.allows(.roster) { showRoster = false }
        if !value.canEdit { showEdit = false }
        if showCancelActivity, value.version != cancelVersion {
            actionError = "活动已更新，请查看最新内容后重新确认。"
            showCancelActivity = false
            cancelReason = ""
            cancelVersion = nil
        }
        if !value.canCancel { showCancelActivity = false; cancelReason = ""; cancelVersion = nil }
        // 签到成功后由签到页展示回执，保留到用户按「完成」。
        if !value.checkedIn && (!value.isRegistered || !value.checkinOpen) { checkin = nil }
        if !["OPEN","CLOSED"].contains(value.phase) ||
            !(value.isRegistered || value.isPending || value.isWaitlisted) { confirmCancel = false }
        activity = value
        verified = watch
        loadError = nil
        onChange(value)
    }

    @MainActor private func observeActivity() async {
        let snapshot = watch
        observing = snapshot
        request = nil
        verified = nil
        loadError = nil
        if owner != snapshot.viewer || activity?.id != activityID {
            closeManagement()
            operation = nil
            actionError = nil
            diaryIssue = nil
            activity = nil
            owner = snapshot.viewer
        }
        guard phase == .active else { return }
        await load()
        while !Task.isCancelled, snapshot == watch {
            do { try await Task.sleep(for: .seconds(current?.refreshInterval() ?? 30)) }
            catch { return }
            guard !Task.isCancelled, snapshot == watch else { return }
            if request == nil, !isWorking { await load() }
        }
    }

    @MainActor private func load() async {
        let snapshot = watch
        guard phase == .active, observing == snapshot, owner == snapshot.viewer, !isWorking else { return }
        let token = UUID()
        request = token
        defer { if request == token { request = nil } }
        do {
            let result = try await APIClient.shared.activity(id: activityID)
            guard request == token, !Task.isCancelled, snapshot == watch else { return }
            guard result.id == activityID else {
                throw APIError.server(code: "NOT_FOUND", message: "找不到本场活动。", status: 404)
            }
            receive(result, for: snapshot.viewer)
        } catch {
            guard request == token, !Task.isCancelled, snapshot == watch else { return }
            verified = nil
            if teamNeedsReview(error) { activity = nil; closeManagement() }
            loadError = (error as? LocalizedError)?.errorDescription ?? "活动加载失败"
        }
    }
}
