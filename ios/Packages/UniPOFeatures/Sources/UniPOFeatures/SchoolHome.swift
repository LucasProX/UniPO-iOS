import SwiftUI
import UniPOCore
import UniPOUI

/// One-tap timetable access also works offline before sign-in.
struct SchoolHome: View {
    private enum Page: Hashable {
        case timetable, editProfile
        #if DEBUG && UNIPO_PERSONAL
        case identities
        #endif
    }

    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size
    @State private var school: String?
    @State private var page: Page?
    @State private var changingSchool = false
    @Binding var panelPresented: Bool
    @Environment(\.campusSearchActive) private var searchActive
    let search: () -> Void

    private var scope: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                #if DEBUG && UNIPO_PERSONAL
                if auth.usingTrialCampus || !auth.isAuthenticated { page = .identities; return }
                #endif
                if auth.isAuthenticated { changingSchool = true }
                else { auth.requireLogin() }
            } label: {
                HStack(spacing: 5) {
                    Text(school ?? (auth.profile?.schoolId != nil ? "我的大学" : "选择大学"))
                        .uniFont(21, weight: .bold)
                        .lineLimit(size.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.85)
                    #if DEBUG && UNIPO_PERSONAL
                    if auth.usingTrialCampus && !size.isAccessibilitySize {
                        Text("体验").uniFont(11,weight:.medium).fixedSize()
                            .foregroundStyle(UniColor.link).padding(.horizontal,5).padding(.vertical,2)
                            .background(UniColor.paper,in:RoundedRectangle(cornerRadius:5,style:.continuous))
                    }
                    #endif
                    if !size.isAccessibilitySize {
                        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(UniColor.tertiary)
                    }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier(auth.isAuthenticated ? "campus.school" : "campus.guest.school")
            #if DEBUG && UNIPO_PERSONAL
            .accessibilityHint(auth.usingTrialCampus || !auth.isAuthenticated ? "切换体验身份或连接校园服务" : "选择学校、学院、专业和入学年份")
            #else
            .accessibilityHint("选择学校、学院、专业和入学年份")
            #endif
            Spacer(minLength: 4)
            Button { page = .timetable } label: {
                HStack(spacing: 4) {
                    if !size.isAccessibilitySize { TimetableEmblem().frame(width:18,height:18).accessibilityHidden(true) }
                    Text("课表").lineLimit(1).fixedSize()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(UniColor.inkSoft)
                .padding(.horizontal, 6).padding(.vertical, 7)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("打开课程表")
            .accessibilityIdentifier("campus.timetable")
            .layoutPriority(1)
            Button(action: search) {
                CampusSearchGlyph().frame(width: 22, height: 22).frame(width: 44, height: 44).contentShape(Rectangle())
                    .opacity(searchActive ? 0 : 1)
            }.accessibilityLabel("搜索").accessibilityIdentifier("campus.search.open")
            Button { if auth.isAuthenticated { page = .editProfile } else { auth.requireLogin() } } label: {
                Group {
                    if let user = auth.profile {
                        UniAvatar(url: user.avatarUrl, name: user.nickname, size: 30, shape: .circle)
                    } else {
                        Image(systemName: "person.crop.circle")
                    }
                }.frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("编辑个人资料").accessibilityIdentifier("campus.editProfile")
        }
        .padding(.leading, 17).padding(.trailing, 5).padding(.top, 1)
        .buttonStyle(TactileButton()).font(.system(size: 20, weight: .medium))
        .onChange(of: page != nil || changingSchool, initial: true) { _, active in panelPresented = active }
        .uniNavigationDestination(item: $page) { target in
            destination(target)
                .environment(auth)
                .toolbar(.visible, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
        }
        .task(id: scope) {
            #if DEBUG && UNIPO_PERSONAL
            if auth.usingTrialCampus { school = "青岚大学"; return }
            #endif
            #if DEBUG && targetEnvironment(simulator)
            if SimulatorSample.current == .feed { school = "青岚大学"; return }
            #endif
            let key = scope
            school = nil
            guard let id = auth.profile?.schoolId else { return }
            let cacheKey = "campus.name.\(AppConfig.apiBaseURL.host ?? "").\(id)"
            school = UserDefaults.standard.string(forKey: cacheKey)
            let calendar = try? await APIClient.shared.academicCalendar()
            guard !Task.isCancelled, key == scope else { return }
            if let name = calendar?.schoolName, !name.isEmpty {
                school = name
                UserDefaults.standard.set(name, forKey: cacheKey)
            }
        }
        .fullScreenCover(isPresented: $changingSchool) {
            GrowthBackgroundSheet(profile: auth.profile) {}.environment(auth)
        }
    }

    @ViewBuilder
    private func destination(_ target: Page) -> some View {
        switch target {
        case .timetable:
            QuickCourseSheet(pushed: true)
        case .editProfile:
            if let profile = auth.profile {
                EditProfileView(profile: profile).id(profile.id)
            } else {
                UniFeedback("请重新登录", systemImage: "person.crop.circle")
            }
        #if DEBUG && UNIPO_PERSONAL
        case .identities:
            TrialPicker()
        #endif
        }
    }
}

// A form may need to save or confirm a discard before dismissing. Never
// offer the generic close button alongside its own cancellation action.
private struct SchoolEditorCloseKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    func managesSchoolClose(_ active: Bool) -> some View {
        preference(key: SchoolEditorCloseKey.self, value: active)
    }
}

struct SchoolSheet<Content: View>: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var editorClose = false
    var showsClose = true
    @ViewBuilder let content: () -> Content
    var body: some View {
        NavigationStack {
            content()
                .onPreferenceChange(SchoolEditorCloseKey.self) { editorClose = $0 }
                .toolbar {
                    if showsClose && !editorClose {
                        UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { dismiss() } }
                    }
                }
        }
        .fullScreenCover(isPresented: Binding(get: { auth.loginRequested }, set: { auth.loginRequested = $0 })) {
            LoginView().environment(auth)
        }
    }
}

struct WallTopics: View {
    var detailReturn: UInt64 = 0
    var onReturn: (() -> Void)? = nil
    var selection: Binding<CampusLane>? = nil
    var reselect: UInt64 = 0
    var leave: ((Int) -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var localLane = CampusLane.all
    @State private var repeatLane: UInt64 = 0
    @GestureState private var origin: CampusLane?
    @Namespace private var postZoom
    @State private var selected: PostView?
    @State private var discussFirst = false
    @State private var localReturn: UInt64 = 0
    @Namespace private var location

    private var scope: String {
        "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(auth.isRestoring):\(auth.isSessionRecoveryPending)"
    }

    var body: some View {
        let current = selection ?? $localLane
        let lane = current.wrappedValue
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(CampusLane.wall) { choice in
                            let active = choice == lane
                            Button {
                                if active { repeatLane &+= 1 }
                                else { withAnimation(reduced ? nil : UniMotion.change) { current.wrappedValue = choice } }
                            } label: {
                                Text(choice.title).font(.subheadline.weight(active ? .semibold : .medium))
                                    .foregroundStyle(active ? Color(uiColor: .systemBackground) : UniColor.secondary)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(UniColor.ink)
                                                .matchedGeometryEffect(id: "lane", in: location)
                                        } else {
                                            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(UniColor.mist)
                                        }
                                    }
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButton()).id(choice)
                            .accessibilityIdentifier("campus.wall." + choice.rawValue)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }.padding(.horizontal, 14)
                }.scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(lane,anchor:.center) }
                    .onChange(of: lane) { _, value in
                        withAnimation(reduced ? nil : UniMotion.change) { proxy.scrollTo(value, anchor: .center) }
                    }
            }
            TabView(selection: current) {
                ForEach(CampusLane.wall) { category in
                    CampusWallPage(lane: category, active: lane == category, reselect: reselect &+ repeatLane,
                                   detailReturn: detailReturn &+ localReturn, expansion: reduced || lane != category ? nil : postZoom,
                                   returned: returnedFromDetail) { post, discussion in
                        discussFirst = discussion
                        selected = post
                    }
                        .accessibilityHidden(lane != category)
                        .tag(category)
                }
            }.tabViewStyle(.page(indexDisplayMode: .never)).id(scope)
                .simultaneousGesture(DragGesture(minimumDistance:24)
                    .updating($origin) { _,state,_ in if state == nil { state = lane } }
                    .onEnded { motion in
                        guard let leave, let start = origin, lane == start,
                              let offset = CampusPaging.step(startX:motion.startLocation.x,dx:motion.translation.width,
                                dy:motion.translation.height,projectedX:motion.predictedEndTranslation.width,wall:start)
                        else { return }
                        leave(offset)
                    })
        }
        .onChange(of: scope) { _, _ in selected = nil }
        .onCampusBlock(auth) { change in
            if change.blocked && selected?.author.uid == change.uid { selected = nil }
        }
        .postPage($selected, comments: discussFirst, expansion: reduced ? nil : postZoom, onReturn: returnedFromDetail)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("campus.wall")
    }

    private func returnedFromDetail() {
        if let onReturn { onReturn() }
        else { localReturn &+= 1 }
    }
}

private struct CampusWallPage: View {
    let lane: CampusLane
    let active: Bool
    let reselect: UInt64
    let detailReturn: UInt64
    let expansion: Namespace.ID?
    let returned: () -> Void
    let open: (PostView,Bool) -> Void
    @Environment(\.scenePhase) private var scene
    @Environment(\.campusContentVisible) private var visible
    @State private var feed = FeedStore()
    @State private var firstPost = false
    @State private var atTop = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(AuthStore.self) private var auth

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    StreamStart(atTop:$atTop).id("wall-start")
                    if feed.items.isEmpty {
                        if auth.isSessionRecoveryPending || feed.waitingForFirstPage { StreamOpening() }
                        else if let error = feed.errorMessage {
                            UniErrorState(error) { Task { if active && visible { await feed.retry() } } }
                        } else if !feed.hasMore {
                            StreamInvitation(title:"这里还没有新 PO",message:"分享今天发生的一件小事吧。",
                                             actionTitle:"写第一条 PO") {
                                if auth.isAuthenticated { firstPost = true } else { auth.requireLogin() }
                            }
                        }
                    }
                    ForEach(feed.posts) { post in
                        PostCardView(post:post,onOpen:{ open($0,false) },onCircleReturn:returned,
                                     onDiscussion:{ open($0,true) })
                            .fromPost(post.id, in: expansion)
                    }
                    StreamFooter(feed: feed, active: active && visible && scene == .active)
                }.padding(.bottom, 20)
            }
            .background(UniColor.paper)
            .refreshable { await reload() }
            .fullScreenCover(isPresented: $firstPost) {
                ComposeSheet(firstBoard: .school, initialTags: [lane == .all ? CampusLane.daily.title : lane.title])
                    .environment(auth)
            }
            .studentPlates(feed.items.map(\.authorUID))
            .task(id: active && visible) { await restore() }
            .onChange(of: detailReturn) { _, _ in
                feed.returnedFromDetail()
                Task { await restore() }
            }
            .onChange(of: feed.isLoading) { _, loading in
                if !loading && feed.errorMessage == nil && feed.requiresRefresh { Task { await restore() } }
            }
            .onChange(of:reselect) { _,_ in returnToTop(proxy) }
            .onReceive(NotificationCenter.default.publisher(for: .campusRepeatTab)) { item in
                if item.object as? Int == AppTab.home.rawValue { returnToTop(proxy) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { note in
                if let left = note.object as? Int64 { feed.recheckCircleCards(left, joined: false) }
                else if note.object == nil { feed.remove(circleID: nil) }
                else if let change = note.object as? ChannelStreamChange {
                    switch change {
                    case .joined(let id): feed.recheckCircleCards(id, joined: true)
                    case .deleted(let topic) where topic.parentId == nil:
                        feed.withdrawStreamEntry(.discussion(topic.circleId, topic.id))
                    default: break
                    }
                }
                Task { await restore() }
            }
            .onCampusBlock(auth) { change in
                if change.blocked { feed.filterStreamAuthor(change.uid) }
                else { feed.invalidateWindow() }
                Task { await restore() }
            }
            .onChange(of: scene) { _, phase in
                if phase == .background, auth.isAuthenticated { feed.remove(circleID: nil) }
                else if phase == .active { Task { await restore() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoPostDeleted)) { note in
                guard let id = note.object as? Int64 else { return }
                feed.withdrawStreamEntry(.post(id))
                Task { await restore() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { note in
                guard let id = note.object as? Int64 else { return }
                feed.refreshMarketReference(id)
                Task { await restore() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoPostUpdated)) { note in
                if let item = note.object as? PostView { feed.replace(item) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoPostPublished)) { _ in
                // A newly published PO must use the live chronology rather than
                // restoring the order of rows read before the publish operation.
                feed.invalidateWindow(restartRanking: true)
                Task { await restore() }
            }
        }
    }

    private func returnToTop(_ proxy: ScrollViewProxy) {
        guard active, visible, scene == .active else { return }
        if atTop { Task { await reload() } }
        else { withAnimation(reduced ? nil : UniMotion.change) { proxy.scrollTo("wall-start",anchor:.top) } }
    }

    private func restore() async {
        guard active, visible, !feed.isLoading, feed.requiresRefresh else { return }
        await reload(preserving: true)
    }

    private func reload(preserving: Bool = false) async {
        guard scene == .active, !auth.isRestoring, !auth.isSessionRecoveryPending else { return }
        await feed.refresh(board: lane.rawValue, preservingWindow: preserving)
    }
}

/// 钟楼、回廊和趴在窗沿的小猫。保持矢量绘制，辅助字号下让出标题空间。
struct SchoolIllustration: View {
    var accent = UniColor.blue
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 140, y: size.height / 76)
            let ink = UniColor.ink
            let blue = accent
            func line(_ points: [CGPoint], color: Color, width: CGFloat = 1.7) {
                var p = Path()
                p.addLines(points)
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
                ctx.fill(Path(ellipseIn: CGRect(x: x-r, y: y-r, width: r*2, height: r*2)), with: .color(color))
            }
            dot(43, 41, 32, blue.opacity(0.09))
            dot(89, 17, 9, UniColor.link.opacity(0.55))
            line([CGPoint(x: 6,y: 68), CGPoint(x: 136,y: 68)], color: ink)
            for x in [12, 70] as [CGFloat] {
                ctx.stroke(Path(CGRect(x: x,y: 40,width: 31,height: 28)), with: .color(blue), lineWidth: 2)
                for n in 0..<3 {
                    let left = x + 5 + 8 * CGFloat(n)
                    line([CGPoint(x:left,y:48), CGPoint(x:left,y:56)], color: blue, width: 3)
                }
            }
            line([CGPoint(x:43,y:68),CGPoint(x:43,y:21),CGPoint(x:57,y:8),CGPoint(x:70,y:21),CGPoint(x:70,y:68)], color: ink, width: 2.2)
            line([CGPoint(x:40,y:22),CGPoint(x:73,y:22)], color: ink)
            dot(56.5, 34, 8, blue)
            line([CGPoint(x:57,y:29), CGPoint(x:57,y:34), CGPoint(x:60,y:35)], color: .white)
            ctx.fill(Path(roundedRect: CGRect(x:51,y:51,width:11,height:17),cornerRadius:5), with: .color(blue))
            var ears = Path()
            ears.addLines([CGPoint(x:102,y:56),CGPoint(x:104,y:40),CGPoint(x:113,y:48),CGPoint(x:121,y:48),CGPoint(x:130,y:40),CGPoint(x:132,y:57)])
            ears.addQuadCurve(to: CGPoint(x:102,y:56), control: CGPoint(x:117,y:78))
            ctx.fill(ears, with:.color(ink))
            dot(111,55,1.5,.white)
            dot(123,55,1.5,.white)
            line([CGPoint(x:115,y:58),CGPoint(x:117,y:60),CGPoint(x:119,y:58)], color: .white, width: 1)
        }.accessibilityHidden(true)
    }
}

/// The same six blocks as a week of classes, with the current period filled.
private struct TimetableEmblem: View {
    var body: some View {
        Canvas { context, size in
            let ink = GraphicsContext.Shading.color(UniColor.link)
            context.scaleBy(x:size.width/20,y:size.height/20)
            context.stroke(Path(roundedRect:CGRect(x:1.5,y:3,width:17,height:15.5),cornerRadius:4.2),
                           with:ink,lineWidth:1.65)
            var line = Path()
            for x: CGFloat in [6,14] {
                line.move(to:CGPoint(x:x,y:1.2))
                line.addLine(to:CGPoint(x:x,y:4.8))
            }
            context.stroke(line,with:ink,style:StrokeStyle(lineWidth:1.85,lineCap:.round))
            for row in 0...1 {
                for col in 0...2 {
                    let block = CGRect(x:4.2 + 4.25 * CGFloat(col),y:7.2 + 4.4 * CGFloat(row),width:3,height:2.9)
                    context.fill(Path(roundedRect:block,cornerRadius:0.75),
                                 with:row == 0 && col == 1 ? ink : .color(UniColor.link.opacity(0.48)))
                }
            }
        }
    }
}
