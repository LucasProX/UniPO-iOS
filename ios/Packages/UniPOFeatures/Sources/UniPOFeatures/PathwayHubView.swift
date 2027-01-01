import SwiftUI
import UniPOCore
import UniPOUI

@MainActor @Observable
final class PathwayBook {
    private(set) var map: PathwayMap?
    private(set) var working = false
    var failure: String?

    @discardableResult
    func update(_ call: () async throws -> PathwayMap) async -> Bool {
        guard !working else { return false }
        working = true
        failure = nil
        defer { working = false }
        do {
            let value = try await call()
            guard !Task.isCancelled else { return false }
            map = value
            return true
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
            return false
        }
    }

    func load() async { await update { try await APIClient.shared.pathways() } }
}

func pathwayYear(_ year: Int) -> String {
    switch year {
    case 1: return "大一"
    case 2: return "大二"
    case 3: return "大三"
    case 4: return "大四"
    default: return "全部年级"
    }
}

extension View {
    func pathwaySurface() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous))
    }
}

struct PathwayHubView: View {
    var planned=false
    @Environment(AuthStore.self) private var auth

    var body: some View {
        Group {
            if auth.isAuthenticated {
                PathwayHome(planned:planned).id(auth.authenticationRevision)
            } else {
                StudyHome(page: .library)
            }
        }
        .background(UniColor.paper)
        .navigationTitle("成长地图")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Keep section names intact at accessibility sizes where three segments would stack glyphs.
struct GuideSectionPicker: View {
    let name: String
    @Binding var selection: Int
    let titles: [String]

    var body: some View {
        UniChoiceBar(name, selection:$selection, titles.enumerated().map { ($0.offset,$0.element) })
    }
}

private struct PathwayHome: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AuthStore.self) private var auth
    @State private var book = PathwayBook()
    @State private var tab:Int

    init(planned:Bool) {
        _tab=State(initialValue:planned ? 2:0)
    }
    @State private var year: Int?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var query = ""
    @State private var category = "全部"
    @State private var editing = false
    @State private var askingCampus = false
    private enum Tool:Hashable { case stories, tracks, compare, watch, demand, corrections }
    @State private var tool:Tool?

    var body: some View {
        ScrollView {
            if let map = book.map {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header(map)
                    GuideSectionPicker(name: "成长地图", selection: $tab, titles: ["四年地图", "知识百科", "我的计划"])
                    if let message = book.failure {
                        UniErrorState(message, retryTitle: "刷新资料") { Task { await book.load() } }
                    }
                    if map.watchAvailable == true {
                        let updates=map.watched().filter { $0.hasUpdate() }.count
                        if tab == 2 || updates > 0 {
                            UniNavigationLink { GuideWatchList(book:book) } label: {
                                HStack {
                                    Label("本校资料提醒",systemImage:updates > 0 ? "bell.badge.fill" : "bell")
                                    Spacer()
                                    Text(updates > 0 ? "\(updates) 项新资料" : "\(map.watched().count) 项订阅")
                                    Image(systemName:"chevron.right").font(.caption)
                                }.font(.subheadline.weight(.medium)).pathwaySurface()
                            }
                        }
                    }
                    switch tab {
                    case 0: years(map)
                    case 1: library(map)
                    default: plans(map)
                    }
                }
                .padding(16)
                .padding(.bottom, 100)
            } else if let message = book.failure {
                UniErrorState(message) { Task { await book.load() } }
            } else {
                UniLoadingState("整理成长地图…")
            }
        }
        .tint(studyGreen)
        .toolbar {
            if let map = book.map {
                UniTopGroup(placement:.topBarTrailing) {
                    Button { tool = .stories } label: { Image(systemName:"bubble.left.and.bubble.right") }
                        .accessibilityLabel("同学经验与问答")
                    UniMenu {
                        UniMenuOption { tool = .tracks } label: {
                            Label("按方向选路线",systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                        }
                        UniMenuOption { tool = .compare } label: { Label("做比较",systemImage:"scalemass") }
                        if map.watchAvailable == true {
                            UniMenuOption { tool = .watch } label: { Label("本校资料提醒",systemImage:"bell") }
                            if map.editor || map.majorEditor == true {
                                UniMenuOption { tool = .demand } label: { Label("同学关注的资料",systemImage:"chart.bar") }
                            }
                        }
                        if map.editor {
                            UniMenuOption { tool = .corrections } label: { Label("处理本校纠错",systemImage:"tray.full") }
                        }
                } label: { UniBarGlyph(.more) }.accessibilityLabel("更多成长工具")
                }
            }
        }
        .uniNavigationDestination(item:$tool) { selected in
            switch selected {
            case .stories: AllPathwayStories(book:book)
            case .tracks: StudyHome(page:.tracks(nil))
            case .compare: StudyHome(page:.compare("cet4"))
            case .watch: GuideWatchList(book:book)
            case .demand:
                if let map = book.map, map.watchAvailable == true && (map.editor || map.majorEditor == true) {
                    GuideDemandView(book:book)
                }
            case .corrections:
                if book.map?.editor == true { PathwayCorrectionQueue(book:book) }
            }
        }
        .task { if book.map == nil { await book.load() } }
        .refreshable { await book.load() }
        .fullScreenCover(isPresented: $askingCampus) {
            // The local search may contain sensitive text. Never use it as the public post body.
            ComposeSheet(initialTags: ["求助"], initialWallType: "QUESTION").environment(auth)
        }
        .fullScreenCover(isPresented: $editing) {
            GrowthBackgroundSheet(profile: auth.profile) {
                year = nil
                Task { await book.load() }
            }
        }
    }

    private func header(_ map: PathwayMap) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Button { editing = true } label: {
                HStack(spacing:8) {
                    Label([map.school,map.major].compactMap { $0 }.joined(separator:" · "),systemImage:"graduationcap")
                        .font(.footnote.weight(.medium)).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName:"pencil").accessibilityLabel("修改成长背景")
                }.frame(minHeight:38).foregroundStyle(UniColor.secondary)
            }.buttonStyle(.plain)
            UniMenu {
                ForEach(PathwayGoal.allCases) { goal in
                    UniMenuOption {
                        Task { await book.update { try await APIClient.shared.changePathwayGoal(map.selecting(goal)) } }
                    } label: {
                        if map.directions.contains(goal) { Label(goal.title,systemImage:"checkmark") }
                        else { Text(goal.title) }
                    }
                }
            } label: {
                HStack(spacing:8) {
                    Text(map.directions.map(\.title).joined(separator:" / ")).font(.title3.bold())
                        .multilineTextAlignment(.leading).foregroundStyle(UniColor.ink)
                    Image(systemName:"chevron.down.circle").foregroundStyle(studyGreen)
                    Spacer()
                }.frame(minHeight:38)
            }
            .disabled(book.working)
            .accessibilityHint("设置成长方向，可以选择多项")
        }.padding(.horizontal,4)
    }

    @ViewBuilder private func years(_ map: PathwayMap) -> some View {
        let selected = year ?? map.studyYear ?? 0
        UniChoiceBar("浏览年级", selection:Binding(get:{ selected },set:{ year = $0 }),
                     values:Array(0...4)) { $0 == 0 ? "全部" : pathwayYear($0) }
        let dates = map.topics.compactMap(\.rule).flatMap { rule in
            [BulletinDraft.parse(rule.expiresAt),rule.deadlineAt.flatMap(BulletinDraft.parse)].compactMap { $0 }
        }
        TimelineView(CampusReadingTimeline(deadlines:dates)) { tick in
            let now = max(tick.date,Date())
            let stage = map.stageGuide(year:selected,now:now)
            let rows = selected == 0 ? map.topics : map.topics(for:selected)
            let rest = rows.filter { stage?.keys.contains($0.id) != true }
            LazyVStack(alignment:.leading,spacing:13) {
                if let stage {
                    stageSummary(stage,now:now)
                        .id(stage.year)
                        .transition(still ? .identity : .opacity)
                    if !rest.isEmpty { Text("更多指南").font(.headline).padding(.horizontal,5) }
                } else if selected != 0 && selected != map.studyYear {
                    Button("返回当前年级") { year = nil }
                }
                if !rest.isEmpty || stage == nil {
                    cards(rest,empty:"这个年级暂时没有待看指南",previewYear:selected != map.studyYear && selected != 0 ? selected : nil)
                }
            }.animation(still ? nil : UniMotion.change,value:selected)
        }
    }

    private func nextLink(_ first:PathwayTopic, stage:GuideStage, next:GuideAction, now:Date) -> some View {
        let detail: (title:String, symbol:String, text:String?)
        switch next {
        case .check: detail = ("核对清单", "checklist", first.steps.first)
        case .source: detail = ("本校依据", "building.columns", first.rule?.sourceName)
        case .steps: detail = ("行动步骤", "arrow.right.circle", first.stageStep(preview:stage.preview,now:now))
        case .plan: detail = ("我的计划", "calendar", first.stageStep(preview:false,now:now))
        }
        return UniNavigationLink {
            if next == .check, auth.profile?.schoolId != nil {
                PathwayCheckView(book:book,topicID:first.id,fromGuide:false)
            } else {
                PathwayDetailView(book:book,topicID:first.id,previewYear:stage.preview ? stage.year : nil,
                                  showSteps:next == .steps || next == .plan)
            }
        } label: {
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:5) {
                    Label("下一步 · " + detail.title,systemImage:detail.symbol)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(studyGreen)
                    if let text=detail.text, !text.isEmpty {
                        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                    }
                }.fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(studyGreen)
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight:30).padding(11)
            .background(UniColor.surface,in:RoundedRectangle(cornerRadius:13,style:.continuous))
        }.buttonStyle(TactileButton(scale:0.98))
    }

    @ViewBuilder private func stageSummary(_ stage:GuideStage,now:Date) -> some View {
        if let first = stage.picks.first {
            let next = first.nextGuideAction(preview: stage.preview, now: now)
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                               : AnyLayout(HStackLayout(spacing:8))
            VStack(alignment:.leading,spacing:11) {
                layout {
                    Label(pathwayYear(stage.year) + (stage.preview ? " · 预览" : " · 当前年级"),systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                        .font(.footnote.bold()).foregroundStyle(studyGreen)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    if stage.preview { Button("返回当前") { year = nil }.font(.footnote.weight(.medium)).frame(minHeight:44) }
                }
                CampusIllustratedHeading(artwork:"guide_year\(stage.year)",width:108,landscape:true) {
                    Text(stage.heading).font(.title3.bold()).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                }
                UniNavigationLink {
                    PathwayDetailView(book:book,topicID:first.id,previewYear:stage.preview ? stage.year : nil)
                } label: {
                    VStack(alignment:.leading,spacing:9) {
                        HStack {
                            Text(first.title.components(separatedBy:" · ").first ?? first.title).font(.headline)
                            Spacer(minLength:4)
                            if first.hasUpdate(at:now) { Text("新资料").font(.caption).foregroundStyle(UniColor.danger) }
                            if first.plan?.favorite == true {
                                Image(systemName:"bookmark.fill").foregroundStyle(UniColor.gold).accessibilityLabel("已收藏")
                            }
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(next == .check ? first.value : first.stageReason(preview:stage.preview,now:now))
                            .font(.subheadline).foregroundStyle(UniColor.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                        if !stage.preview, first.eligibleDeadline(now) != nil, let deadline = first.rule?.deadlineAt {
                            Label(ActivityTime.short(deadline)+" 截止",systemImage:"clock")
                                .font(.subheadline.weight(.medium)).foregroundStyle(studyGreen)
                        }
                        if first.needsLocalCheck {
                            let eligibility = first.rule?.guideDeadlinePassed(at:now) == true
                                ? "本期办理已截止，等待新通知" : (first.rule?.eligibilityTitle ?? "本校资格待核实")
                            Text(stage.preview ? "报考条件请按本人入学年份核实" : eligibility)
                                .font(.footnote).foregroundStyle(UniColor.secondary)
                        }
                    }.foregroundStyle(UniColor.ink).multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
                nextLink(first, stage: stage, next: next, now: now)
                ForEach(stage.picks.dropFirst()) { other in
                    Divider()
                    UniNavigationLink {
                        PathwayDetailView(book:book,topicID:other.id,previewYear:stage.preview ? stage.year : nil)
                    } label: {
                        HStack(spacing:9) {
                            Text(other.title).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                            Spacer(minLength:4)
                            if other.hasUpdate() { Text("新资料").font(.caption).foregroundStyle(UniColor.danger) }
                            if other.plan?.favorite == true { Image(systemName:"bookmark.fill").foregroundStyle(UniColor.gold) }
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight:44).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                }
            }.padding(16)
            .background(LinearGradient(colors:[studyGreen.opacity(0.10),studyGreen.opacity(0.045)],
                                       startPoint:.topLeading,endPoint:.bottomTrailing),
                        in:RoundedRectangle(cornerRadius:21,style:.continuous))
        }
    }

    @ViewBuilder private func library(_ map: PathwayMap) -> some View {
        HStack {
            Image(systemName: "magnifyingglass")
            TextField("查四六级、实习、保研…", text: $query)
            if !query.isEmpty {
                Button { query = "" } label: { UniBarGlyph(.clear).frame(width: 32, height: 24).contentShape(Rectangle()) }.accessibilityLabel("清空搜索")
            }
        }.pathwaySurface()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(["全部"] + Set(map.topics.map(\.groupName)).sorted(), id: \.self) { item in
                    Button { category = item } label: {
                        Text(item).uniFont(14, weight: .semibold)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .foregroundStyle(category == item ? UniColor.actionInk : UniColor.ink)
                            .background(category == item ? UniColor.selectedFill : UniColor.surface, in: Capsule())
                    }
                }
            }
        }
        let question=GuideQuestion(query)
        if category == "全部", question.compare, question.topics.count >= 2 {
            UniNavigationLink {
                StudyHome(page:.comparePair(question.topics[0],question.topics[1]))
            } label: { Label("对比这两项",systemImage:"scalemass").pathwaySurface() }
        }
        if category == "全部", let route=question.route {
            UniNavigationLink {
                StudyHome(page:.route(route))
            } label: { Label("看完整路线",systemImage:"point.topleft.down.to.point.bottomright.curvepath").pathwaySurface() }
        }
        let matches = map.topics.filter { (category == "全部" || $0.groupName == category) && $0.matches(query,parsed:question) }
        if matches.isEmpty, book.failure == nil, !book.working,
           category == "全部", question.route == nil,
           !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(spacing: 12) {
                Image(systemName:"books.vertical").font(.system(size:34,weight:.light)).foregroundStyle(UniColor.link).frame(width:54,height:54)
                    .accessibilityHidden(true)
                Text("暂时没有相关指南").font(.headline)
                Text("可以请同学分享办事经验和通知出处。搜索词不会自动填进帖子。")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { askingCampus = true } label: {
                    Label("问本校同学", systemImage: "bubble.left.and.bubble.right")
                }
                .buttonStyle(UniAction(primary:true)).buttonBorderShape(.capsule)
                Button("查看全部指南") { query = "" }.frame(minHeight: 44)
            }
            .padding().frame(maxWidth: .infinity)
        } else {
            cards(matches, empty: "没有匹配的指南，换个关键词或类别")
        }
    }

    @ViewBuilder private func plans(_ map: PathwayMap) -> some View {
        let planned = map.topics.filter { $0.plan?.state == "PLANNED" }.sorted {
            ($0.plan?.remindAt ?? "z") < ($1.plan?.remindAt ?? "z")
        }
        let done = map.topics.filter { $0.plan?.state == "DONE" }
        Text("下一步 · \(planned.count)").uniFont(19, weight: .bold)
        cards(planned, empty: "还没有计划，打开一条指南来安排下一步")
        let saved = map.topics.filter { $0.plan?.favorite == true }
        if !saved.isEmpty {
            DisclosureGroup {
                ForEach(saved) { topic in
                    UniNavigationLink {
                        PathwayDetailView(book: book, topicID: topic.id)
                    } label: {
                        HStack(spacing: 10) {
                            Text(topic.title).font(.body).foregroundStyle(UniColor.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight:44).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                    if topic.id != saved.last?.id { Divider() }
                }
            } label: {
                Label("我收藏的指南 · \(saved.count)",systemImage:"bookmark.fill")
                    .font(.headline).frame(minHeight:44)
            }.pathwaySurface()
        }
        section("已完成", done)
        section("暂不适用", map.topics.filter { $0.plan?.state == "SKIPPED" })
        Text("这里记录你自己的行动，不发放经验或金币。收藏的经验帖也可以在「我的」中查看。")
            .uniFont(13).foregroundStyle(UniColor.secondary)
    }

    @ViewBuilder private func section(_ title: String, _ rows: [PathwayTopic]) -> some View {
        if !rows.isEmpty {
            Text(title).uniFont(19, weight: .bold)
            cards(rows, empty: "")
        }
    }

    @ViewBuilder private func cards(_ rows: [PathwayTopic], empty: String, previewYear:Int? = nil) -> some View {
        if rows.isEmpty, book.failure == nil, !book.working {
            CampusEmptyState(title: empty) { LibraryIllustration() }
        }
        if !rows.isEmpty {
            GuideTime(rules: rows.compactMap(\.rule)) { now in
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(rows) { topic in
                        topicLink(topic, previewYear: previewYear, now: now)
                    }
                }
            }
        }
    }

    private func topicLink(_ topic: PathwayTopic, previewYear: Int?, now: Date) -> some View {
        let next = topic.nextGuideAction(preview: previewYear != nil, now: now)
        let inspectPlan = tab == 2 && topic.plan?.state == "PLANNED" && next != .source &&
            topic.plan?.sourceChanged != true && topic.rule?.usable(at: now) != false
        let summary = topic.guideSummary(preview: previewYear != nil || tab == 1, planned: tab == 2, now: now)
        return UniNavigationLink {
            PathwayDetailView(book: book, topicID: topic.id, previewYear: previewYear, showSteps: inspectPlan)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                topicMetadata(topic, preview: previewYear != nil, now: now)
                Text(topic.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(summary).font(.subheadline).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let rule = topic.rule, previewYear == nil {
                    let status = rule.guideDeadlinePassed(at: now) ? "本期办理已截止" : rule.eligibilityTitle
                    Text("\(rule.scopeTitle) · \(status)").font(.footnote.weight(.semibold))
                        .foregroundStyle(rule.usable(at:now) ? UniColor.link : UniColor.secondary)
                }
                if previewYear == nil, let alert = topic.plan?.sourceAlert {
                    Label(alert,systemImage:"arrow.clockwise").font(.footnote).foregroundStyle(UniColor.warmLabel)
                }
                if previewYear == nil, topic.plan?.sourceChanged == true {
                    Label("参考资料有变，请重新核对。",systemImage:"doc.text.magnifyingglass")
                        .font(.footnote).foregroundStyle(UniColor.warmLabel)
                }
                if previewYear == nil, let at = topic.plan?.remindAt, topic.plan?.remindedAt == nil {
                    Label(ActivityTime.short(at), systemImage: "bell").font(.footnote)
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(UniColor.ink)
            .pathwaySurface()
        }
        .buttonStyle(.plain)
    }

    private func topicMetadata(_ topic: PathwayTopic, preview: Bool, now: Date) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 7) {
                if let priority = topic.guidePriority(preview:preview) {
                    UniChip(priority, tint: topic.rank < 2 ? UniColor.link : UniColor.secondary)
                }
                Text(topic.groupName).font(.caption).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if stacked { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
            if !stacked || topic.watch != nil || topic.plan?.favorite == true {
                HStack(spacing: 9) {
                    if topic.hasUpdate(at: now) { UniChip("新资料",tint:UniColor.danger) }
                    else if topic.watch != nil {
                        Image(systemName: "bell.fill").foregroundStyle(studyGreen).accessibilityLabel("已订阅")
                    }
                    if topic.plan?.favorite == true {
                        Image(systemName: "bookmark.fill").foregroundStyle(UniColor.link).accessibilityLabel("已收藏")
                    }
                    if !stacked { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }
}
