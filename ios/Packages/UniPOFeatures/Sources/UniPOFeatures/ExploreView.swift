import SwiftUI
import UniPOCore
import UniPOUI

struct ExploreView: View {
    private enum Page: Hashable {
        case market, circles, activities, growth, notices, poll, cat, dish, place, campus, letters, scanner, tools
        case activity(Int64)
        case tool(ToolKind)

        @MainActor @ViewBuilder
        var content: some View {
            switch self {
            case .market: CampusGate { MarketBrowser() }
            case .circles: CampusGate { ChannelDirectory() }
            case .activities: ActivityListView(pushed: true)
            case .growth: AchievementsView()
            case .notices: SchoolBulletinsView()
            case .poll: CampusGate { CampusBoard(kind: .poll) }
            case .cat: CampusGate { CampusBoard(kind: .cat) }
            case .dish: CampusGate { CampusBoard(kind: .dish) }
            case .place: CampusMapView()
            case .campus: CampusHubView()
            case .letters: LetterWall()
            case .scanner: CampusScanner()
            case .tools: ToolsHubView(pushed: true)
            case .tool(let kind): ToolsHubView(initial: kind, pushed: true)
            case .activity(let id): ActivityDetailView(activityID: id, showsClose: false)
            }
        }
    }

    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .subheadline) private var fourCharacters: CGFloat = 60
    @State private var page: Page?
    @State private var searching = false
    @State private var events: [ActivityView] = []
    @State private var recent: [ToolKind] = []
    @State private var loadedScope: String?
    @State private var reload = 0

    private struct Shortcut: Identifiable {
        let name: String
        let asset: String
        let entry: Page
        var id: String { name }
        init(_ name: String, _ asset: String, _ entry: Page) {
            self.name = name
            self.asset = asset
            self.entry = entry
        }
    }
    private let doors = [
        Shortcut("跳蚤市场", "service_market", .market),
        Shortcut("兴趣圈", "service_circle", .circles),
        Shortcut("校园活动", "service_events", .activities),
        Shortcut("校内通知", "service_notices", .notices),
        Shortcut("成长地图", "service_growth", .growth),
        Shortcut("工具箱", "service_tools", .tools)
    ]
    private let nearby = [
        Shortcut("校园猫", "scene_cat", .cat),
        Shortcut("食堂口碑", "scene_food", .dish),
        Shortcut("地图办事", "scene_library", .place)
    ]
    private var scope: String {
        "\(AppConfig.apiBaseURL.absoluteString):\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("探索").uniFont(23, weight: .bold).foregroundStyle(UniColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { searching = true } label: {
                    CampusSearchGlyph().frame(width: 22, height: 22)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .opacity(searching ? 0 : 1)
                }.accessibilityLabel("搜索校园").accessibilityIdentifier("explore.search.open")
                Button { page = .scanner } label: {
                    ServiceGlyph(.finder, size: 23, ink: UniColor.ink)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("扫一扫")
            }
            .buttonStyle(TactileButton())
            .padding(.leading, 20).padding(.trailing, 9)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    shortcuts
                    letters
                    if loadedScope == scope, !events.isEmpty { activities }
                    campusLife
                    if loadedScope == scope, !recent.isEmpty { recentTools }
                    Divider().opacity(0.65)
                    Button { page = .campus } label: {
                        HStack(spacing: 11) {
                            ServiceGlyph(.school, size: 21)
                            Text("校园共建").uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
                            Spacer()
                            moreIndicator
                        }
                        .frame(minHeight: 45).contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton())
                }
                .padding(.horizontal, 20).padding(.top, 9).padding(.bottom, 24)
                .frame(maxWidth: 750)
            }
            .scrollIndicators(.hidden).refreshable { await load() }
        }
        .background(UniColor.surface.ignoresSafeArea())
    }

    private var moreIndicator: some View {
        Image(systemName: "chevron.forward").font(.caption2.weight(.medium))
            .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
    }

    private var campusLife: some View {
        VStack(spacing: 8) {
            section("校园生活", "校园投票", .poll)
            let columns = size.isAccessibilitySize ? 1 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(nearby) { door in
                    Button { page = door.entry } label: {
                        UniColor.mist
                            .frame(height: size.isAccessibilitySize ? 128 : 87)
                            .overlay { Image(door.asset).resizable().scaledToFill().saturation(0.78) }
                            .overlay {
                                LinearGradient(colors: [.clear, .black.opacity(0.63)], startPoint: .center, endPoint: .bottom)
                            }
                            .overlay(alignment: .bottomLeading) {
                                Text(door.name).uniFont(14, weight: .semibold).foregroundStyle(.white).padding(10)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(TactileButton(scale: 0.985))
                    .accessibilityLabel(door.name)
                    .accessibilityIdentifier("explore." + door.asset)
                }
            }
        }
    }

    private var recentTools: some View {
        VStack(spacing: 6) {
            section("最近使用", "全部工具", .tools)
            ForEach(recent.prefix(4)) { kind in
                Button { page = .tool(kind) } label: {
                    HStack(spacing: 13) {
                        ToolArtwork(kind: kind, size: 23)
                        Text(kind.info.name).uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
                        Spacer()
                        moreIndicator
                    }
                    .frame(minHeight: 47).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton())
                .accessibilityIdentifier("explore.recent." + kind.rawValue)
            }
        }
    }

    var body: some View {
        dashboard
            .campusSearchLayer(isPresented: $searching, trailingCenter: 79)
            .onChange(of: searching) { _, open in
                if open { PilotJournal.shared.record(.coreOpen, owner: auth.profile?.id) }
                else { reload += 1 }
            }
            .task(id: "\(scope):\(reload)") { await load() }
            .uniNavigationDestination(item: $page) { target in
                target.content
                    .environment(auth)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbar(.hidden, for: .tabBar)
            }
            .onChange(of: page) { before, after in
                if after != nil { PilotJournal.shared.record(.coreOpen, owner: auth.profile?.id) }
                else if before != nil { reload += 1 }
            }
    }

    @ViewBuilder private var shortcuts: some View {
        // Preserve each original illustration. Let all six labels change
        // columns together when a four-character title no longer fits.
        if size.isAccessibilitySize {
            shortcutGrid(columns: 1)
        } else {
            let cell: CGFloat = 43 + fourCharacters.rounded(.up)
            ViewThatFits(in: .horizontal) {
                shortcutGrid(columns: 3).frame(minWidth: cell * 3 + 20)
                shortcutGrid(columns: 2).frame(minWidth: cell * 2 + 10)
                shortcutGrid(columns: 1)
            }
        }
    }

    private func shortcutGrid(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 8) {
            ForEach(doors) { door in
                Button { page = door.entry } label: {
                    HStack(spacing: 7) {
                        Image(door.asset).renderingMode(.original).resizable().scaledToFit()
                            .frame(width: 35, height: 35).accessibilityHidden(true)
                        Text(door.name).uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale: 0.975)).accessibilityLabel(door.name)
                .accessibilityIdentifier("explore." + door.asset)
            }
        }
    }

    private var letters: some View {
        Button { page = .letters } label: {
            HStack(spacing: 10) {
                Image("publish_letter").renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 35, height: 35).accessibilityHidden(true)
                let layout = size >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text("表白墙").uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("读一封同学的来信").uniFont(13).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 2)
                moreIndicator
            }
            .multilineTextAlignment(.leading)
            .padding(.leading, 10).padding(.trailing, 15).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.985))
        .accessibilityLabel("表白墙").accessibilityIdentifier("explore.letters")
    }

    private var activities: some View {
        TimelineView(.periodic(from:.now,by:60)) { tick in
            let upcoming = events.filter { event in
                guard let end = ActivityTime.parse(event.endsAt) else { return false }
                return end > tick.date && event.phase != "ENDED" && event.phase != "CANCELLED"
            }
            if !upcoming.isEmpty {
                VStack(spacing:8) {
                    section("近期活动","全部活动",.activities)
                    ScrollView(.horizontal,showsIndicators:false) {
                        LazyHStack(alignment:.top,spacing:13) {
                            ForEach(upcoming.prefix(5)) { event in
                                Button { page = .activity(event.id) } label: {
                                    ExploreEvent(event:event,now:tick.date)
                                        .frame(width:size.isAccessibilitySize ? 260 : 242,alignment:.leading)
                                }
                                .buttonStyle(TactileButton(scale:0.985))
                                .accessibilityIdentifier("explore.event.\(event.id)")
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollClipDisabled()
                }
            }
        }
    }

    private func section(_ name: String, _ more: String, _ dest: Page) -> some View {
        HStack {
            Text(name).uniFont(18, weight: .semibold).foregroundStyle(UniColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { page = dest } label: {
                HStack(spacing: 5) {
                    Text(more).uniFont(13)
                    moreIndicator
                }.foregroundStyle(UniColor.secondary).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(TactileButton()).accessibilityLabel(more)
        }
    }

    private func load() async {
        let key = scope
        let version = reload
        let library = ToolLibrary(owner: auth.profile?.id)
        recent = library.shelf.recent.filter { $0 != .schedule }
        // Keep rows in place during a back transition, never across identities or schools.
        if loadedScope != key { events = [] }
        loadedScope = key
        guard auth.profile?.schoolId != nil else { return }
        let response = try? await APIClient.shared.activities(tab: "recommend", cursor: nil, limit: 8)
        guard !Task.isCancelled, key == scope, version == reload else { return }
        events = (response?.items ?? []).filter {
            guard let end = ActivityTime.parse($0.endsAt) else { return false }
            return end > Date() && $0.phase != "CANCELLED"
        }.sorted { $0.startsAt < $1.startsAt }
    }
}

private struct ExploreEvent: View {
    let event: ActivityView
    private let starts: String
    private let ongoing: Bool
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var still

    init(event:ActivityView,now:Date) {
        self.event = event
        let seconds = ActivityTime.parse(event.startsAt)?.timeIntervalSince(now)
        let underway = event.phase == "ONGOING" || (seconds ?? .infinity) <= 0
        ongoing = underway
        if underway { starts = "进行中" }
        else if let seconds, seconds < 60 { starts = "即将开始" }
        else if let seconds, seconds < 3600 { starts = "\(Int(seconds / 60)) 分钟后开始" }
        else { starts = seconds == nil ? "时间待确认" : ActivityTime.short(event.startsAt) }
    }

    private var seat: String {
        if event.isDisqualified { return "已取消资格" }
        if event.isRegistered { return event.checkedIn ? "已签到" : "已报名" }
        if event.isWaitlisted { return "候补中" }
        if event.isPending { return "报名审核中" }
        if event.isRejected { return "审核未通过" }
        if event.phase == "OPEN" && event.requireApproval { return "报名需审核" }
        if event.phase == "OPEN" && event.isFull { return event.waitlistEnabled ? "可候补" : "已满员" }
        return event.phaseLabel
    }

    private var badge: String {
        // A cached signup phase must not invite signups once the clock has crossed the start.
        if ongoing, !event.isRegistered, !event.isWaitlisted, !event.isPending,
           !event.isDisqualified, !event.isRejected { return "" }
        return seat == starts ? "" : seat
    }

    private var spoken: String {
        let exact = ActivityTime.range(event.startsAt,event.endsAt)
        let relative = starts == ActivityTime.short(event.startsAt) ? "" : starts
        return [event.title,badge,relative,exact,event.location].filter { !$0.isEmpty }.joined(separator:"，")
    }

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            poster
                .frame(height:126)
                .overlay {
                    if !size.isAccessibilitySize { caption }
                }
                .clipShape(RoundedRectangle(cornerRadius:11,style:.continuous))
            if size.isAccessibilitySize {
                if !badge.isEmpty {
                    Text(badge).font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
                }
                Text(starts).font(.subheadline.bold()).foregroundStyle(UniColor.ink)
            }
            Text(event.title).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                .lineLimit(size.isAccessibilitySize ? nil : 2).padding(.top,2)
            if !event.location.isEmpty {
                HStack(alignment:.firstTextBaseline,spacing:4) {
                    Image(systemName:"mappin").font(.footnote.weight(.semibold))
                    Text(event.location).uniFont(13).lineLimit(size.isAccessibilitySize ? nil : 2)
                }.foregroundStyle(UniColor.secondary)
            }
        }
        .multilineTextAlignment(.leading).contentShape(Rectangle())
        .accessibilityElement(children:.ignore).accessibilityLabel(spoken)
    }

    private var caption: some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            Text(starts).uniFont(14, weight: .semibold).monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .animation(still ? nil : UniMotion.change, value: starts)
            Spacer(minLength: 2)
            if !badge.isEmpty {
                HStack(spacing: 3) {
                    if event.isRegistered {
                        Image(systemName: "checkmark").font(.caption2.weight(.semibold))
                    }
                    Text(badge).uniFont(12, weight: .medium)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background {
            LinearGradient(stops: [
                .init(color: .clear, location: 0.34),
                .init(color: .black.opacity(0.15), location: 0.56),
                .init(color: .black.opacity(0.76), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    private var poster: some View {
        UniColor.mist.overlay {
            if let url = AppConfig.absoluteURL(event.coverUrl) {
                RemoteImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() }
                    else { fallback }
                }
            } else { fallback }
        }.clipped().accessibilityHidden(true)
    }

    private var fallback: some View {
        Image(scene).resizable().scaledToFill().saturation(0.72)
    }

    private var scene: String {
        let title = event.title.lowercased()
        if ["摄影", "影展", "相机", "拍照", "photo walk"].contains(where: { title.contains($0) }) { return "scene_lake" }
        if title.contains("吉他") || title.contains("音乐") { return "scene_guitar" }
        if title.contains("猫") { return "scene_cat" }
        if title.contains("读书") { return "scene_library" }
        switch event.category {
        case "SPORTS", "VOLUNTEER": return "scene_forest"
        case "CULTURE", "COMPETITION": return "scene_paint"
        default: return "scene_campus"
        }
    }
}
