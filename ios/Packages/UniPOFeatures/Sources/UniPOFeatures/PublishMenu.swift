import SwiftUI
import UniPOCore
import UniPOUI

struct PublishMenu: View {
    @Environment(AuthStore.self) private var auth
    let close: () -> Void
    @State private var closing = false
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var drag: CGFloat = 0
    @GestureState private var trackingGrip = false
    @State private var menuHeight: CGFloat = 367
    @State private var headerHeight: CGFloat = 62
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var phase
    @State private var organizer: ActivityOrganizerProfile?
    @State private var verified: ActivityWatch?
    private var watch: ActivityWatch {
        ActivityWatch(viewer: TeamViewer(auth), phase: phase, slot: route?.id ?? "")
    }
    @State private var route: Route?
    @State private var submitted = false
    @State private var pendingReview = false
    @State private var receipt = false
    @State private var more: Route?
    @State private var ready = false
    private enum Route: String, Identifiable {
        case post, help, buddy, lost, confession, story, poll, event, sale, group, drafts, cat, dish, place
        var id: String { rawValue }
    }

    private var choicesBody: some View {
        VStack(alignment:.leading,spacing:0) {
            primaryActions
            quickActions
            UniInsetRule().padding(.vertical, 6)
            if phase == .active, verified == watch, organizer?.canPublish == true {
                action("创建活动","calendar.badge.plus",.event)
            }
            action("校园互助","person.2",.help,detail:"求助、搭子、失物",expandable:true)
            if more == .help {
                choices {
                    option("问同学","questionmark.bubble",.help)
                    option("找搭子","person.2",.buddy)
                    option("失物招领","magnifyingglass",.lost)
                }
            }
            action("留下校园足迹","map",.place,detail:"校猫、食堂、地图",expandable:true)
            if more == .place {
                choices {
                    option("记录校猫","pawprint",.cat)
                    option("推荐菜品","fork.knife",.dish)
                    option("补充地点","mappin.and.ellipse",.place)
                }
            }
        }
        .padding(.horizontal,18).padding(.bottom,12)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
            guard height > 0, height.isFinite, menuHeight != height else { return }
            withAnimation(reduce || !ready ? nil : UniMotion.settle) { menuHeight = height }
        }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .global)
            .updating($trackingGrip) { _, down, _ in down = true }
            .onChanged { event in
                guard route == nil, !closing else { return }
                let dy = event.translation.height
                // The upper stop resists over-travel. Stretch the bottom edge
                // instead of pulling a transparent gap through the safe area.
                drag = dy < 0 ? (reduce ? 0 : -18 * (-dy / (80 - dy))) : dy
            }
            .onEnded { event in
                guard route == nil, !closing else { return }
                let delta = event.translation.height
                let landing = event.predictedEndTranslation.height
                if delta > 104 || (delta > 22 && landing > 190) {
                    dismiss()
                } else {
                    returnGrip()
                }
            }
    }

    private func returnGrip() {
        guard drag != 0, !closing else { return }
        withAnimation(reduce ? nil : UniMotion.settle) { drag = 0 }
    }

    private func dismiss() {
        guard !closing else { return }
        closing = true
        if reduce { close(); return }
        withAnimation(UniMotion.fold, completionCriteria: .logicallyComplete) {
            ready = false
        } completion: { close() }
    }

    private var grip: some View {
        VStack(spacing: 0) {
            Capsule().fill(UniColor.tertiary.opacity(0.27)).frame(width: 35, height: 4)
                .scaleEffect(x: reduce ? 1 : (1 + min(0.30, abs(drag) / 230)), y: 1)
                .padding(.top, 10).accessibilityHidden(true)
            header
        }
        .contentShape(Rectangle())
        .simultaneousGesture(dismissDrag)
        .onChange(of: trackingGrip) { _, tracking in
            // Interrupted drags do not always receive onEnded.
            if !tracking { returnGrip() }
        }
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
            if height > 0 && height.isFinite { headerHeight = height }
        }
    }

    private func launcher(in size: CGSize) -> some View {
        let bottom: CGFloat = heightClass == .compact ? 12 : 28
        let limit = max(92, size.height - headerHeight - bottom - 18)
        return VStack(spacing: 0) {
            grip
            ScrollView {
                choicesBody
                    .opacity(ready || reduce ? 1 : 0)
                    .offset(y: ready || reduce ? 0 : 18)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(limit, menuHeight))
        }
        .padding(.bottom, bottom)
        .frame(maxWidth: 590)
        .background(UniColor.surface)
        .clipShape(PublishOutline(progress: ready || reduce ? 1 : 0))
        .shadow(color: UniColor.artInk.opacity(0.12), radius: 26, y: -4)
        .scaleEffect(x: 1, y: 1 + max(0, -drag) / max(100, headerHeight + min(menuHeight, limit) + bottom),
                     anchor: .bottom)
        .offset(y: max(0, drag))
        // RootView already isolates the tab underneath. Keep each action
        // reachable without turning the decorative grip into an AX alert.
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { dismiss() }
    }

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .bottom) {
                Color.black.opacity(ready ? 0.28 * (1 - min(1, max(0, drag / 480))) : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .accessibilityHidden(true)
                launcher(in: area.size)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .allowsHitTesting(!closing)
        .accessibilityHidden(route != nil)
        .tint(UniColor.link)
        .buttonStyle(TactileButton())
        .sensoryFeedback(.selection,trigger:more)
        .onAppear {
            guard !closing else { return }
            withAnimation(reduce ? nil : UniMotion.expand) { ready = true }
        }
        .task {
            await Task.yield()
            guard !Task.isCancelled, !closing, route == nil else { return }
            headingFocused = true
        }
        .task(id: watch) { await refreshPublishing() }
        .onReceive(NotificationCenter.default.publisher(for:.marketChanged)) { _ in
            if route == .sale { submitted = true }
        }
        .onReceive(NotificationCenter.default.publisher(for:.unipoPostPublished)) { _ in submitted = true }
        .onChange(of: TeamViewer(auth)) { _, _ in
            verified = nil
            organizer = nil
            route = nil
            close()
        }
        .fullScreenCover(item:$route,onDismiss:{
            if pendingReview { pendingReview = false; receipt = true }
            else if submitted { dismiss() }
        }) { destination in
            editor(destination).environment(auth)
        }
        .uniAlert("已提交审核",isPresented:$receipt) {
            Button("知道了") { dismiss() }
        } message: { Text("可以在校园共建的「我的投稿」里查看进度。") }
    }

    /// Recheck the visible launch point after a school, session or foreground
    /// change. An already-open activity editor owns its draft and permission checks.
    @MainActor private func refreshPublishing() async {
        guard !Task.isCancelled else { return }
        let expected = watch
        verified = nil
        guard route == nil else { return }
        organizer = nil
        guard phase == .active, auth.isAuthenticated else { return }
        while !Task.isCancelled, expected == watch, auth.isAuthenticated {
            let profile = try? await APIClient.shared.activityOrganizerProfile()
            guard !Task.isCancelled, expected == watch, auth.isAuthenticated else { return }
            var interval = 45.0
            if profile?.canPublish == true {
                let access = try? await APIClient.shared.capabilities().withCurrentTeams(atSchool: expected.viewer.school)
                guard !Task.isCancelled, expected == watch, auth.isAuthenticated else { return }
                if let deadline = access?.nextTeamExpiry {
                    interval = max(1, min(interval, deadline.timeIntervalSinceNow))
                }
            }
            withAnimation(reduce ? nil : UniMotion.change) {
                organizer = profile
                verified = expected
            }
            do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            if interval < 45, expected == watch { verified = nil }
        }
    }

    @ViewBuilder private func editor(_ target: Route) -> some View {
        switch target {
        case .sale: CampusDestination.sell.destination
        case .group: ChannelPostPicker { submitted = true }
        case .post: ComposeSheet()
        case .help: ComposeSheet(initialTags:["求助"])
        case .buddy: ComposeSheet(initialTags:["找搭子"])
        case .lost: ComposeSheet(initialTags:["失物招领"])
        case .confession: ComposeSheet(initialTags:["表白墙"])
        case .story: PublishStory { submitted = true }
        case .poll: CampusComposer(kind:.poll,suggested:"投票") { pendingReview = true }
        case .cat: CampusComposer(kind:.cat) { pendingReview = true }
        case .dish: CampusComposer(kind:.dish) { pendingReview = true }
        case .place: CampusComposer(kind:.place) { pendingReview = true }
        case .drafts: SchoolSheet { ProfileDrafts() }
        case .event:
            if let organizer { CreateActivityView(profile:organizer,onPublished:{ submitted = true }) }
            else { CampusPageUnavailable("当前身份无法发布活动") }
        }
    }

    private var header: some View {
        HStack(spacing:12) {
            Text("发布").uniFont(21, weight: .bold).foregroundStyle(UniColor.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("publish.heading")
                .accessibilityFocused($headingFocused)
            Spacer(minLength:0)
            Button { route = .drafts } label: {
                ViewThatFits(in:.horizontal) {
                    Label("草稿箱",systemImage:"doc.text").fixedSize()
                    Image(systemName:"doc.text")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(UniColor.link)
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .accessibilityLabel("草稿箱")
            Button { dismiss() } label: {
                UniMorphMark(open: ready, source: .plus).frame(width: 18, height: 18)
                    .foregroundStyle(UniColor.inkSoft)
                    .frame(width: 32, height: 32).background(UniColor.paper, in: Circle())
                    .frame(width:44,height:44).contentShape(Rectangle())
            }
            .accessibilityLabel("取消发布")
        }
        .padding(.leading,20).padding(.trailing,10).padding(.top,2).padding(.bottom,7)
    }

    private var primaryActions: some View {
        let tiles = textSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return tiles {
            PublishTile(letter: false, ready: ready) { route = .post }
            PublishTile(letter: true, ready: ready) { route = .confession }
        }
        .padding(.top, 4)
    }

    private var quickActions: some View {
        let columns = textSize.isAccessibilitySize ? 1 : (textSize >= .xLarge ? 2 : 4)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns),
                         spacing: 12) {
            quick("发闲置", "service_market", .sale, order: 0)
            quick("圈内话题", "service_circle", .group, order: 1)
            quick("发起投票", "service_poll", .poll, order: 2)
            quick("分享经验", "service_growth", .story, order: 3)
        }
        .padding(.top, 15).padding(.bottom, 8)
    }

    private func quick(_ name: String, _ asset: String, _ target: Route, order: Int) -> some View {
        let wide = textSize.isAccessibilitySize
        let layout = wide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 7))
        return Button { route = target } label: {
            layout {
                Image(asset).renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 45, height: 45)
                    .offset(y: ready || reduce ? 0 : 9)
                    .opacity(ready || reduce ? 1 : 0)
                    .animation(reduce ? nil : (ready ? UniMotion.entry(order + 1) : UniMotion.feedback), value: ready)
                    .accessibilityHidden(true)
                Text(name).uniFont(14, weight: .medium)
                    .foregroundStyle(UniColor.ink).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 54, alignment: wide ? .leading : .center)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
    }

    private func action(_ title:String,_ symbol:String,_ target:Route,detail:String? = nil,expandable:Bool = false) -> some View {
        let expanded = more == target
        return Button {
            if expandable {
                withAnimation(reduce ? nil : UniMotion.transition) { more = expanded ? nil : target }
            } else {
                if target == .event {
                    guard phase == .active, verified == watch, organizer?.canPublish == true else { return }
                }
                route = target
            }
        } label: {
            HStack(spacing:13) {
                Image(systemName:symbol).font(.body.weight(.medium))
                    .foregroundStyle(UniColor.link)
                    .frame(width:26).accessibilityHidden(true)
                Text(title).font(.body.weight(.medium)).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal:false,vertical:true).layoutPriority(1)
                Spacer(minLength:0)
                if let detail, textSize < .xLarge {
                    Text(detail).uniFont(12).foregroundStyle(UniColor.tertiary).lineLimit(1).minimumScaleFactor(0.85)
                }
                Image(systemName:expandable ? "chevron.down" : "chevron.forward")
                    .font(.caption.weight(.semibold)).foregroundStyle(UniColor.tertiary)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .animation(reduce ? nil : UniMotion.change,value:expanded)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical,8).frame(minHeight:48).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(expandable ? (expanded ? "已展开" : "已收起") : "")
        .accessibilityHint(detail ?? "")
    }

    private func choices<Content:View>(@ViewBuilder entries:() -> Content) -> some View {
        let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:0))
                                         : AnyLayout(HStackLayout(spacing:4))
        return layout { entries() }
            .padding(.vertical,6).padding(.horizontal,8)
            .uniInsetCard(.neutral, radius: 17)
            .padding(.vertical, 4)
            .transition(reduce ? .identity : .asymmetric(
                insertion: .opacity.combined(with: .offset(y: -7)),
                removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))))
    }

    private func option(_ title:String,_ symbol:String,_ target:Route) -> some View {
        let stacked = textSize >= .xxLarge
        let layout = stacked ? AnyLayout(HStackLayout(spacing:10)) : AnyLayout(VStackLayout(spacing:6))
        return Button { route = target } label: {
            layout {
                Image(systemName:symbol).font(.body.weight(.medium)).foregroundStyle(UniColor.link)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
            }
            .frame(maxWidth:.infinity,minHeight:stacked ? 50 : 63,alignment:stacked ? .leading : .center)
            .padding(.horizontal,stacked ? 8 : 0).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

/// Keep the two original entry illustrations local to the publish surface.
/// Text is measured first, including when the two tiles stack for larger type.
private struct PublishTile: View {
    let letter: Bool
    let ready: Bool
    let tap: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize

    private var accent: Color { Color(hex: letter ? 0xF98CA4 : 0xA2D8DF) }
    private var text: Color {
        if scheme == .dark { return Color(hex: letter ? 0xFFC6D1 : 0xEDF7F8) }
        return Color(hex: letter ? 0x902747 : 0x22282A)
    }
    private var base: Color {
        if scheme == .dark { return Color(hex: letter ? 0x3B202F : 0x233338) }
        return Color(hex: letter ? 0xFFF0F3 : 0xEBF7F8)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        let size: CGFloat = textSize.isAccessibilitySize ? 62 : 82
        return Button(action: tap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(letter ? "表白墙" : "发 PO").uniFont(20, weight: .bold)
                Text(letter ? "写封来信" : "图文动态").uniFont(13, weight: .medium)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.up.right").font(.footnote.bold())
                    .frame(width: 27, height: 27).background(text.opacity(0.10), in: Circle())
                    .padding(.top, 10).accessibilityHidden(true)
            }
            .foregroundStyle(text).multilineTextAlignment(.leading)
            .padding(14).frame(maxWidth: .infinity, minHeight: 113, alignment: .leading)
            .background(alignment: .bottomTrailing) {
                GeometryReader { bounds in
                    let side = min(size, max(46, bounds.size.width - 82))
                    Image(letter ? "publish_letter" : "publish_po").renderingMode(.original)
                        .resizable().scaledToFit().frame(width: side, height: side)
                        .rotationEffect(.degrees(ready || reduce ? 0 : (letter ? 10 : -12)))
                        .offset(x: 0, y: ready || reduce ? 2 : 21)
                        .animation(reduce ? nil : UniMotion.transition.delay(letter ? 0.04 : 0), value: ready)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .accessibilityHidden(true)
                }
            }
            .background(RadialGradient(colors: [accent.opacity(0.31), Color.clear],
                                       center: .bottomTrailing, startRadius: 0, endRadius: 154))
            .background(base).clipShape(shape)
            .overlay(shape.strokeBorder(contrast == .increased ? text : accent.opacity(0.19), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButton(scale: 0.967))
        .accessibilityLabel(letter ? "表白墙" : "发 PO")
        .accessibilityHint(letter ? "写封来信" : "发布图文动态")
        .accessibilityIdentifier(letter ? "publish.letter" : "publish.post")
    }
}

/// Grow one outline from the middle tab. Clipping the frame keeps the text,
/// photographs and symbols at their actual aspect ratio during expansion.
private struct PublishOutline: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let p = min(1, max(0, progress))
        let w = 40 + (rect.width - 40) * p
        let h = 40 + (rect.height - 40) * p
        let area = CGRect(x: rect.midX - w / 2, y: rect.maxY - h - 44 * (1 - p),
                          width: w, height: h)
        let radius = 20 + p * 11
        return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 20 * (1 - p),
                                      bottomTrailingRadius: 20 * (1 - p), topTrailingRadius: radius,
                                      style: .continuous).path(in: area)
    }
}
