import SwiftUI
import UniPOCore
import UniPOUI

extension CampusKind {
    var label: String {
        switch self {
        case .poll: return "校园投票"
        case .cat: return "校园猫图鉴"
        case .dish: return "食堂口碑"
        case .place: return "新生地图"
        case .entry: return "选项与作品"
        case .story: return "故事与近况"
        case .review: return "窗口评价"
        }
    }

    var createLabel: String {
        switch self {
        case .poll: return "发起投票"
        case .cat: return "添加猫咪"
        case .dish: return "推荐菜品"
        case .place: return "标注地点"
        case .entry: return "提交作品"
        case .story: return "补充故事或救助进展"
        case .review: return "评价这个窗口"
        }
    }

    var icon: String {
        switch self {
        case .poll: return "chart.bar.fill"
        case .cat: return "pawprint.fill"
        case .dish: return "fork.knife"
        case .place: return "map.fill"
        case .entry: return "photo"
        case .story: return "heart.text.square"
        case .review: return "star.fill"
        }
    }
}

/// 工具中心也使用这个门。换校或换号时销毁旧的列表、图片选择和报告预览。
struct CampusGate<Content: View>: View {
    @Environment(AuthStore.self) private var auth
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let profile = auth.profile {
            if let school = profile.schoolId {
                content().id("\(profile.id)-\(school)-\(auth.authenticationRevision)")
            } else {
                UniEmptyState(icon: "building.columns", title: "请先选择学校", message: "在个人资料中补充校园信息后再来。")
            }
        } else {
            UniEmptyState(icon: "person.crop.circle", title: "登录后查看本校内容",
                          actionTitle: "登录", action: { auth.requireLogin() })
        }
    }
}

struct CampusHubView: View {
    var body: some View {
        CampusGate { CampusLanding() }
            .navigationTitle("校园共建")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct CampusMapView: View {
    var body: some View {
        CampusGate { CampusBoard(kind: .place) }
    }
}

private struct CampusLanding: View {
    @Environment(\.scenePhase) private var phase
    @State private var generation = 0
    @State private var canReview = false
    @State private var pendingCount = 0
    @State private var problem: String?
    @Environment(AuthStore.self) private var auth

    var body: some View {
        UniDirectory {
            Section {
                UniNavigationLink {
                    CampusBoard(kind: .poll)
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "checkmark.bubble.fill").uniFont(30, weight: .bold)
                        Text("今天，大家来选").uniFont(23, weight: .bold)
                        Text("发起投票、征集校园摄影，或邀同学参加一场挑战。")
                            .uniFont(14).foregroundStyle(.white.opacity(0.9))
                    }.foregroundStyle(.white).padding(.vertical, 12)
                }
                .listRowBackground(LinearGradient(colors: [UniColor.artNavy, Color(hex: 0x434347)],
                                                  startPoint: .leading, endPoint: .trailing))
            }
            Section("同学一起记录") {
                destination(.cat, "认识校园猫，补充故事与救助进展")
                destination(.dish, "按价格、排队和口碑挑选下一餐")
                destination(.place, "找打印店、补卡点和雨天路线")
                UniNavigationLink { CampusYearView() } label: {
                    Label("我的学期与年度报告", systemImage: "calendar.badge.checkmark")
                }
            }
            Section {
                UniNavigationLink {
                    CampusBoard(kind: .poll, scope: "mine")
                } label: {
                    Label("我的投稿", systemImage: "tray.full")
                }
                if canReview {
                    UniNavigationLink {
                        CampusBoard(kind: .poll, scope: "queue")
                    } label: {
                        Label("校园审核", systemImage: "person.badge.shield.checkmark")
                            .badge(pendingCount > 0 ? "有待处理" : "")
                    }
                }
                if let problem {
                    UniErrorState(problem) { Task { await loadPermissions() } }
                }
            } footer: {
                Text("由本校同学发起和维护。内容经校内审核后发布，办事规则请同时核实学校原文。")
            }
        }
        .tint(UniColor.blue)
        .task(id:phase == .active) {
            if phase == .active { await loadPermissions() }
        }
        .onChange(of:phase) { _, next in
            if next == .background {
                generation += 1
                canReview = false
                pendingCount = 0
                problem = nil
            }
        }
        .refreshable { await loadPermissions() }
    }

    private func destination(_ kind: CampusKind, _ description: String) -> some View {
        UniNavigationLink { CampusBoard(kind: kind) } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.label).uniFont(16, weight: .semibold)
                    Text(description).uniFont(13).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: kind.icon).foregroundStyle(UniColor.blue) }
        }
    }

    private func loadPermissions() async {
        guard phase == .active else { return }
        generation += 1
        let attempt = generation
        let revision = auth.authenticationRevision
        let school = auth.profile?.schoolId
        canReview = false
        pendingCount = 0
        do {
            let page = try await APIClient.shared.campusPage(kind: .poll, mode: "mine")
            guard !Task.isCancelled, attempt == generation, revision == auth.authenticationRevision,
                  school == auth.profile?.schoolId, phase == .active else { return }
            if page.canReview {
                let queue = try await APIClient.shared.campusPage(kind: .poll, mode: "queue")
                guard !Task.isCancelled, attempt == generation, revision == auth.authenticationRevision,
                      school == auth.profile?.schoolId, phase == .active else { return }
                canReview = queue.canReview
                pendingCount = queue.items.count
            }
            problem = nil
        } catch {
            if !Task.isCancelled, attempt == generation, revision == auth.authenticationRevision,
               school == auth.profile?.schoolId, phase == .active { problem = error.localizedDescription }
        }
    }
}

struct CampusBoard: View {
    private enum PollPage: String, Hashable { case mine, queue }
    private struct Request: Equatable {
        let owner: String
        let query: CampusQuery
        let active: Bool
    }
    let kind: CampusKind
    var scope = ""
    @Environment(AuthStore.self) private var auth
    @State private var selection = "最新"
    @State private var requestingWorks = false
    @State private var finding = false
    @State private var keyword = ""
    @State private var loaded: Request?
    @State private var pages = CampusBoardPages()
    private var items: [CampusItem] { pages.items }
    private var cursor: String? { pages.cursor }
    @State private var loading = false
    @State private var generation = 0
    @State private var errorText: String?
    @State private var composing = false
    private var canReview: Bool { current && pages.canReview && !loading }
    @State private var mapTarget: CampusItem?
    @State private var pollPage: PollPage?
    @State private var ballotClock = Date()
    @Environment(\.scenePhase) private var phase
    private var ownerKey:String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(auth.profile?.collegeId ?? 0):\(auth.profile?.majorId ?? 0):\(kind.rawValue):\(scope):\(selection)"
    }

    private var searchable: Bool { kind.isPublicBoard && scope.isEmpty }
    private var watch: Request {
        Request(owner:ownerKey,query:CampusQuery(searchable && finding ? keyword : ""),active:phase == .active)
    }
    private var current: Bool { watch.active && loaded == watch }
    private var searchPrompt: String {
        switch kind {
        case .cat: return "猫咪名字、别名或故事"
        case .dish: return "菜名、食堂或窗口"
        case .place: return "地点、校区或办事说明"
        default: return "投票标题、说明或主题"
        }
    }

    private var visibleItems: [CampusItem] {
        guard current else { return [] }
        if scope == "mine" { return items.filter { !$0.isPreset } }
        guard kind == .poll && mode == "open" else { return items }
        return items.filter { !$0.ballotClosed(at:ballotClock) }
    }

    private var nextOpenEnd: Date? {
        guard current, kind == .poll && mode == "open" else { return nil }
        return items.compactMap { $0.ballotClosed(at:ballotClock) ? nil : $0.endsAt.flatMap(BulletinDraft.parse) }.min()
    }

    private var emptyPollTitle: String {
        if !watch.query.text.isEmpty { return "没有找到相关投票" }
        switch mode {
        case "open": return "还没有进行中的投票"
        case "closed": return "还没有已结束的投票"
        case "participated": return "你还没投过票"
        default: return "本校还没有投票"
        }
    }

    private var title: String {
        scope == "queue" ? "校园审核" : scope == "mine" ? "我的投稿" : kind.label
    }

    private var filters: [String] {
        switch kind {
        case .cat: return ["最新", "人气榜"] + kind.categories
        case .dish: return ["最新", "最受欢迎", "十元以内", "排队 ≤ 5 分钟", "新生推荐", "本周新品", "夜宵", "小吃"]
        case .poll: return ["最新","进行中","我投过","已结束"]
        case .place: return ["最新"] + kind.categories
        default: return []
        }
    }

    private var mode: String {
        if !scope.isEmpty { return scope }
        switch selection {
        case "人气榜", "最受欢迎": return "top"
        case "进行中": return "open"
        case "已结束": return "closed"
        case "我投过": return "participated"
        case "十元以内": return "budget"
        case "排队 ≤ 5 分钟": return "quick"
        case "本周新品": return "new"
        default: return "latest"
        }
    }

    private var hint: String {
        if scope == "queue" { return "核对公开资料、肖像授权与照片背景。猫咪精确位置、恶意人身评比和个人联系方式必须退回。" }
        if scope == "mine" { return "点开投稿可查看处理结果或撤回。上级主题下架时，关联投稿也会停止展示。" }
        switch kind {
        case .cat: return "请勿公开猫咪位置。紧急情况请联系学校值班人员。"
        case .dish: return "人气按评价总星数排序。价格和排队时间仅供参考。"
        case .place: return "地图仅标出已加载地点。出发前请核实开放时间。"
        default: return "本校同学发起，每场一票。仅限自愿参与的作品，禁止人身评比。"
        }
    }

    var body: some View {
        UniDirectory {
            Section {
                if kind != .poll || !scope.isEmpty { Text(hint).uniFont(13).foregroundStyle(.secondary) }
                if scope.isEmpty {
                    if searchable && finding {
                        CampusKeywordField(text:$keyword,prompt:searchPrompt,sensitive:true,identifier:"campus.keyword")
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(filters, id: \.self) { name in
                                Button { selection = name } label: {
                                    Text(kind == .poll && name == "最新" ? "全部" : name)
                                        .font(.subheadline.weight(selection == name ? .semibold : .regular))
                                        .fixedSize().padding(.horizontal,12).padding(.vertical,8)
                                        .foregroundStyle(selection == name ? UniColor.actionInk : UniColor.ink)
                                        .background(selection == name ? UniColor.actionFill : UniColor.paper,in:Capsule())
                                        .frame(minHeight:44).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(selection == name ? .isSelected : [])
                            }
                        }
                    }
                    if kind == .place && current && !items.isEmpty {
                        CampusPlacesMap(items: items) { mapTarget = $0 }.frame(height: 255)
                    }
                    if kind == .dish {
                        Button { composing = true } label: {
                            Label(kind.createLabel, systemImage: "plus.circle.fill").uniFont(16, weight: .semibold)
                        }
                    }
                }
            }
            Section {
                if let problem = watch.query.problem {
                    UniEmptyState(icon:"magnifyingglass",title:problem,actionTitle:"清空搜索") { keyword = "" }
                } else if !current || (items.isEmpty && loading) {
                    UniLoadingState("正在加载…")
                } else { results }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .toolbar {
            if searchable {
                UniTopItem(placement:.topBarTrailing) {
                    Button {
                        finding.toggle()
                        if !finding { keyword = "" }
                    } label: {
                        if finding { UniBarGlyph(.close) } else { Image(systemName: "magnifyingglass") }
                    }
                    .accessibilityLabel(finding ? "关闭搜索" : "搜索" + kind.label)
                    .accessibilityIdentifier("campus.search")
                }
            }
            if kind == .poll && scope.isEmpty {
                UniTopGroup(placement:.topBarTrailing) {
                    UniMenu {
                        UniMenuOption("征集作品", systemImage:"photo.stack") {
                            requestingWorks = true
                            composing = true
                        }
                        UniMenuOption("我的投稿", systemImage:"tray.full") {
                            pollPage = .mine
                        }
                        if canReview {
                            UniMenuOption("待审核与纠错", systemImage:"person.badge.shield.checkmark") {
                                if canReview { pollPage = .queue }
                            }
                        }
                    } label: { UniBarGlyph(.more) }.accessibilityLabel("更多操作")
                    Button { requestingWorks=false; composing=true } label: {
                        Image(systemName:"plus")
                    }.accessibilityLabel("发起投票")
                }
            }
        }
        .uniNavigationDestination(item: $mapTarget) { item in CampusDetail(id: item.id, canReview: canReview) }
        .uniNavigationDestination(item: $pollPage) { page in
            if kind == .poll && scope.isEmpty && (page == .mine || canReview) {
                CampusGate { CampusBoard(kind:.poll,scope:page.rawValue) }
            } else { UniFeedback("当前无法打开投票管理", systemImage:"lock") }
        }
        .task(id: watch) { [snapshot = watch] in
            guard snapshot.active, snapshot == watch, !Task.isCancelled else { return }
            ballotClock = Date()
            await load(reset:true,debounce:loaded?.query != snapshot.query,restoring:loaded == snapshot)
        }
        .task(id: nextOpenEnd) {
            guard let end = nextOpenEnd else { return }
            let interval = end.timeIntervalSinceNow
            if interval > 0 {
                do { try await Task.sleep(for:.seconds(interval + 0.05)) } catch { return }
            }
            guard !Task.isCancelled, mode == "open" else { return }
            ballotClock = Date()
        }
        .onChange(of:phase) { _, value in
            if value == .background {
                generation += 1
                pages = CampusBoardPages(); errorText = nil; loaded = nil; mapTarget = nil
                if pollPage == .queue { pollPage = nil }
                finding = false; keyword = ""
                loading = false
            }
        }
        .refreshable { await load(reset: true) }
        .fullScreenCover(isPresented: $composing) {
            CampusComposer(kind: kind, suggested: requestingWorks && kind == .poll ? "摄影" : selection) {}
        }
    }

    @ViewBuilder private var results: some View {
        let rows = visibleItems
        if rows.isEmpty && errorText == nil && cursor == nil {
            if !watch.query.text.isEmpty {
                UniEmptyState(icon:"magnifyingglass",title:kind == .poll ? emptyPollTitle : "没有找到相关内容",
                              actionTitle:selection == "最新" ? "清空关键词" : "查看全部") {
                    keyword = ""; selection = "最新"
                }
            } else if kind == .poll && scope.isEmpty {
                if mode != "latest" {
                    UniEmptyState(icon:"chart.bar",title:emptyPollTitle,actionTitle:"查看全部投票") { selection = "最新" }
                } else {
                    UniEmptyState(icon:"checkmark.bubble",title:emptyPollTitle,actionTitle:"发起投票") {
                        requestingWorks = false; composing = true
                    }
                }
            } else if searchable && selection != "最新" {
                UniEmptyState(icon:kind.icon,title:"这个分类还没有记录",actionTitle:"查看全部") {
                    selection = "最新"
                }
            } else {
                UniEmptyState(icon:scope == "queue" ? "checkmark.seal" : kind.icon,
                              title:scope == "queue" ? "已全部处理" : "这里还没有记录",
                              message:scope.isEmpty ? "换个分类看看，或贡献第一条内容。" : nil)
            }
        }
        ForEach(rows) { item in
            UniNavigationLink {
                CampusDetail(id:item.id,canReview:canReview)
            } label: {
                if item.kind == .poll && scope.isEmpty { CampusBallotPreview(item:item) }
                else { CampusRow(item:item) }
            }
            .accessibilityIdentifier(item.kind == .poll ? "campus.poll.open.\(item.id)" : "campus.item.open.\(item.id)")
        }
        if let errorText { UniErrorState(errorText) { Task { await load(reset:cursor == nil) } } }
        else if cursor != nil {
            Button(loading ? "加载中…" : "加载更多") { Task { await load(reset:false) } }
                .disabled(loading)
        }
    }

    @MainActor private func load(reset: Bool, debounce:Bool = false, restoring:Bool = false) async {
        guard phase == .active, !Task.isCancelled, reset || (current && !loading && cursor != nil) else { return }
        generation += 1
        let token = generation
        let snapshot = watch
        let goal = restoring && loaded == snapshot ? pages.depth : 1
        if reset {
            if !restoring || !scope.isEmpty || loaded != snapshot { pages = CampusBoardPages() }
            loaded = snapshot
        }
        loading = true
        errorText = nil
        defer { if token == generation { loading = false } }
        guard snapshot.query.problem == nil else { return }
        do {
            if debounce && !snapshot.query.text.isEmpty {
                try await Task.sleep(for:.milliseconds(300))
            }
            guard !Task.isCancelled, token == generation, snapshot == watch else { return }
            let tag = kind.categories.contains(selection) ? selection : nil
            let order = mode
            if reset {
                let fresh = try await CampusBoardPages.reload(kind:kind,scope:scope,depth:goal) { next in
                    guard token == generation && snapshot == watch else { throw CancellationError() }
                    return try await APIClient.shared.campusPage(kind:kind,mode:order,tag:tag,cursor:next,q:snapshot.query.text)
                }
                guard !Task.isCancelled, token == generation, snapshot == watch else { return }
                pages = fresh
            } else {
                let page = try await APIClient.shared.campusPage(kind:kind,mode:order,tag:tag,cursor:cursor,q:snapshot.query.text)
                guard !Task.isCancelled, token == generation, snapshot == watch else { return }
                try pages.append(page,kind:kind,scope:scope)
            }
            if mode == "open" { ballotClock = Date() }
        } catch {
            if token == generation && !Task.isCancelled && snapshot == watch {
                if reset || !scope.isEmpty || (error as? URLError)?.code == .cannotParseResponse {
                    pages = CampusBoardPages()
                }
                errorText = error.localizedDescription
            }
        }
    }
}

struct CampusBallotPreview: View {
    let item: CampusItem
    @Environment(\.dynamicTypeSize) private var type

    @ViewBuilder private var question: some View {
        CampusIllustratedHeading(artwork:item.ballotArtwork,width:70) {
            VStack(alignment:.leading,spacing:7) {
                Text(item.title).font(.title3.bold()).foregroundStyle(UniColor.ink)
                    .lineLimit(type.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal:false,vertical:true)
                if let teaser = item.teaser {
                    switch teaser {
                    case .options(let titles,let more):
                        ForEach(titles.indices,id:\.self) { index in
                            HStack(alignment:.firstTextBaseline,spacing:8) {
                                Text(index == 0 ? "A" : "B")
                                    .font(.caption.weight(.bold)).foregroundStyle(UniColor.violet)
                                    .accessibilityHidden(true)
                                Text(titles[index]).font(.subheadline).foregroundStyle(UniColor.secondary)
                                    .lineLimit(type.isAccessibilitySize ? nil : 1)
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                        }
                        if more > 0 {
                            Text("另有 \(more) 项").font(.caption).foregroundStyle(.secondary)
                        }
                    case .winner(let name,let votes,let tied):
                        Text(tied > 1 ? "\(tied) 项并列第一 · 各 \(votes) 票" : "第一名 · \(votes) 票")
                            .font(.caption.weight(.semibold)).foregroundStyle(UniColor.warmLabel)
                            .monospacedDigit().fixedSize(horizontal:false,vertical:true)
                        Text(tied > 1 ? "\(name) 等" : name)
                            .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                            .lineLimit(type.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal:false,vertical:true)
                    case .noVotes:
                        Text("本次没有获票选项").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }.multilineTextAlignment(.leading)
        }
    }

    private func statusSymbol(_ phase:CampusBallotPhase) -> String {
        switch phase {
        case .finished: return item.points > 0 ? "trophy.fill" : "checkmark.circle"
        case .verifying: return "hourglass"
        case .removedChoice: return "info.circle"
        case .voted: return "checkmark.circle.fill"
        default: return "clock"
        }
    }

    var body: some View {
        let start = Date()
        let dates = [item.endsAt.flatMap(BulletinDraft.parse)].compactMap { $0 }.filter { $0 > start }
        TimelineView(.explicit([start] + dates)) { tick in
            let status = item.ballotPhase(at:max(tick.date,Date()))
            let closed = status == .finished || status == .verifying
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) :
                AnyLayout(HStackLayout(spacing:8))
            VStack(alignment:.leading,spacing:10) {
                if item.restrictedPoll, let path = item.imageUrl {
                    CampusPrivateThumbnail(path:path,pixels:720) {
                        UniColor.mist.overlay(Image(systemName:"lock").foregroundStyle(.secondary))
                    }.frame(maxWidth:.infinity).frame(height:140).clipped().clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
                } else if let url = item.imageUrl.flatMap(AppConfig.absoluteURL) {
                    RemoteImage(url:url,sizing:.pixels(720)) { state in
                        if case .success(let image) = state { image.resizable().scaledToFill() }
                        else { UniColor.mist.overlay(Image(systemName:"photo")) }
                    }.frame(maxWidth:.infinity).frame(height:140).clipped()
                        .clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
                }
                layout {
                    Label(item.audience.title + " · " + (item.category == "投票" ? "同学投票" : item.category),
                          systemImage:item.category == "猫咪评选" ? "pawprint.fill" : "chart.bar.fill")
                        .font(.caption.bold()).foregroundStyle(UniColor.violet)
                    if type < .xxLarge { Spacer(minLength:0) }
                    Label(status.label,systemImage:statusSymbol(status))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(closed || status == .removedChoice ? UniColor.warmLabel : item.voted ? UniColor.jade : UniColor.link)
                }
                question
                if !item.body.isEmpty && item.body != CampusDraft.pollNote && item.body != item.title {
                    Text(item.body).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(type.isAccessibilitySize ? 4 : 2).fixedSize(horizontal:false,vertical:true)
                }
                layout {
                    Text(item.showsChoiceTotals ? "\(item.points) 票" : "\(item.points) 人参与")
                        .font(.subheadline.bold()).monospacedDigit()
                    if let end = item.endsAt {
                        Text(ActivityTime.short(end) + " 截止").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical,8)
            .accessibilityElement(children:.combine)
            .accessibilityHint(status == .finished ? "打开完整结果" : "打开投票详情")
        }
    }
}

struct CampusRow: View {
    let item: CampusItem
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let line = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8))
            : AnyLayout(HStackLayout(alignment:.top,spacing:12))
        let tags = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:5))
            : AnyLayout(HStackLayout(spacing:6))
        VStack(alignment: .leading, spacing: 8) {
            line {
                if item.restrictedPoll, let path = item.imageUrl {
                    CampusPrivateThumbnail(path:path,pixels:360) {
                        UniColor.mist.overlay(Image(systemName:"lock").foregroundStyle(.secondary))
                    }.frame(width:68,height:68).clipShape(RoundedRectangle(cornerRadius:UniRadius.control,style:.continuous))
                } else if let url = item.imageUrl.flatMap(AppConfig.absoluteURL) {
                    RemoteImage(url: url) { phase in
                        if case .success(let image) = phase { image.resizable().scaledToFill() }
                        else { UniColor.mist.overlay(Image(systemName: item.kind.icon)) }
                    }.frame(width: 68, height: 68).clipShape(RoundedRectangle(cornerRadius: UniRadius.control))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).uniFont(17, weight: .semibold).foregroundStyle(UniColor.ink)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle).uniFont(14).foregroundStyle(.secondary)
                    }
                    if let stats { Text(stats).uniFont(13, weight: .medium).foregroundStyle(UniColor.blue) }
                }
            }
            tags {
                UniChip(item.category, tint: UniColor.blue)
                if !item.live || item.closed { UniChip(item.statusText) }
                if item.flagged { UniChip("有举报", tint: UniColor.danger) }
                if item.voted { UniChip("已支持", tint: UniColor.blue) }
            }
            if let ends = item.endsAt {
                Text("截止 \(ActivityTime.short(ends))").uniFont(12).foregroundStyle(.secondary)
            } else {
                Text(ActivityTime.short(item.publishedAt ?? item.submittedAt)).uniFont(12).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }

    private var stats: String? {
        switch item.kind {
        case .dish:
            let price = String(format: "%.2f", Double(item.priceCents ?? 0) / 100)
            let rating = item.averageRating.map { String(format: "%.1f 星 · %d 条评价", $0, item.samples) } ?? "暂无评价"
            return "¥\(price) · 排队 \(item.waitMinutes ?? 0) 分钟\n\(rating)"
        case .poll: return item.showsChoiceTotals ? "\(item.points) 票" : nil
        case .entry: return item.isPreset && !item.closed ? nil : "\(item.points) 票"
        case .cat: return "\(item.points) 人喜欢"
        case .review: return "\(item.rating ?? 0) 星"
        default: return nil
        }
    }
}
