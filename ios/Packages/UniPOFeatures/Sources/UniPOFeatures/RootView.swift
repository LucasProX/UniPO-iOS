import SwiftUI
import UserNotifications
import UIKit
import UniPOCore
import UniPOUI

private struct CampusFeedVisibleKey: EnvironmentKey { static let defaultValue = true }
private struct CampusContentVisibleKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var campusFeedVisible: Bool {
        get { self[CampusFeedVisibleKey.self] }
        set { self[CampusFeedVisibleKey.self]=newValue }
    }
    var campusContentVisible: Bool {
        get { self[CampusContentVisibleKey.self] }
        set { self[CampusContentVisibleKey.self]=newValue }
    }
}

public enum AppTab: Int, CaseIterable {
    case home, explore, messages, profile
}

enum CampusAppearance: String, CaseIterable, Identifiable {
    static let key = "campus.interface.appearance"
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var preferredScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public struct RootView: View {
    @AppStorage(CampusAppearance.key) private var appearance: CampusAppearance = .system
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var tab: AppTab = .home
    @State private var showCompose = false
    @State private var routed: CampusDestination?
    @State private var presentGrowth = false
    @State private var unreadCount = 0
    @State private var systemUnread = 0
    @State private var reactionUnread = 0
    @State private var messageUnread = 0
    @State private var newFollowers = 0
    @State private var groupCounter = GroupCounter.empty
    @State private var updates = InboxUpdates()
    @State private var unreadRequest = UUID()
    @State private var pendingCheckin: CheckinTarget?
    @State private var pendingConversationId: Int64?
    @State private var conversationLaunch = UUID()
    @State private var pendingTab: AppTab?
    @State private var pendingPublish = false
    @State private var initialRouteResolved = false
    @State private var lastVerifiedUserID: Int64?
    // 首次从访客登录保留导航。已验证的账号退出或更换时销毁其所有子页面。
    @State private var accountGeneration: UInt64 = 0
    /// 打开私信对话时收起底栏：对话页的输入框在底部，底栏会把它整个盖住。
    @State private var threadOpen = false
    @State private var showRecoveryProgress = false

    private var identityKey: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.isSessionRecoveryPending)"
    }

    // Changing school is an in-place profile edit. Only rebuild the school-scoped inbox.
    private var inboxKey: String { "\(identityKey):\(auth.profile?.schoolId ?? 0)" }

    public init() {
        // 调试用：xcrun simctl launch booted com.unipo.app -tab explore
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-tab"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            switch ProcessInfo.processInfo.arguments[index + 1] {
            case "messages": _tab = State(initialValue: .messages)
            case "explore": _tab = State(initialValue: .explore)
            case "achievements":
                _tab = State(initialValue: .explore)
                _presentGrowth = State(initialValue: true)
            case "profile": _tab = State(initialValue: .profile)
            default: _tab = State(initialValue: .home)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-compose") {
            _showCompose = State(initialValue: true)
        }
        if ProcessInfo.processInfo.arguments.contains("-messages") {
            _tab = State(initialValue: .messages)
        }
    }

    private var contentVisible: Bool {
        scenePhase == .active && routed == nil && !presentGrowth && pendingCheckin == nil &&
            !showCompose && !auth.loginRequested && !auth.isSessionRecoveryPending
    }

    // Older profiles can omit the onboarding field. AuthStore requires onboarding only for false.
    private var profileReady: Bool { auth.isAuthenticated && auth.profile?.onboardingCompleted != false }

    // Legacy runtimes keep a bar inside the navigation root. Pushes and cancelled
    // edge pops then carry the same UITabBar as the rest of that root. No
    // bottom padding, glass overlay or gesture competes with the system bar.
    private func withDock<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .safeAreaInset(edge:.bottom,spacing:0) {
                if dockVisible {
                    DockBar(tab:$tab,isAuthenticated:profileReady,unreadCount:unreadCount,
                            onNavigate:claimExplicitNavigation,
                            onCompose:{ requestDockAction(nil) },
                            onRequestAuth:{ requestDockAction($0) })
                        .frame(maxWidth:.infinity)
                }
            }
    }

    private func tabRoot<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let page = content()
        return NavigationStack {
            withDock { page }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var dockedPages: some View {
        campusPages
            .background(UniColor.surface.ignoresSafeArea())
            .preferredColorScheme(appearance.preferredScheme)
            .fullScreenCover(isPresented: $presentGrowth, onDismiss: resolveCourseShortcut) { SchoolSheet { AchievementsView() }.environment(auth) }
    }

    private var observedPages: some View {
        dockedPages
            .onChange(of: tab) { _, value in if value != .messages { threadOpen = false } }
            .onChange(of: auth.profile?.schoolId) { before, after in
                if !auth.isSessionRecoveryPending && !auth.isRestoring {
                    CourseAlerts.shared.activate(owner:auth.profile?.id,school:after)
                }
                guard before != nil else { return }
                if !auth.isSessionRecoveryPending { LaunchNoticeInbox.shared.discard() }
                pendingConversationId = nil
                threadOpen = false
                resetUnread()
            }
            .onChange(of: auth.loginRequested) { _, requested in
                if requested { LaunchNoticeInbox.shared.discard() }
            }
            .onChange(of: auth.isSessionRecoveryPending) { _, pending in
                guard !pending, !auth.loginRequested, pendingTab != nil || pendingPublish else { return }
                if profileReady { finishLogin() }
                else if !auth.isAuthenticated { auth.requireLogin() }
            }
            .onAppear { PilotJournal.shared.purgeExpired() }
            .onChange(of: scenePhase) { _, phase in
                updates.synchronize(auth:auth,active:phase == .active)
                if phase == .active {
                    PilotJournal.shared.purgeExpired()
                    resolveCourseShortcut()
                    if !auth.isSessionRecoveryPending && !auth.isRestoring {
                        CourseAlerts.shared.activate(owner:auth.profile?.id,school:auth.profile?.schoolId)
                    }
                    Task { await refreshPushRegistration() }
                }
                if phase == .active, auth.recoveryError != nil, !auth.loginRequested {
                    Task { await auth.restore() }
                }
            }
    }

    private var sessionPages: some View {
        observedPages
            // The tab stays mounted under the launcher. Only independent editors
            // own a full-screen presentation, so cancellation keeps the old tab.
            .allowsHitTesting(!showCompose)
            .accessibilityHidden(showCompose || auth.loginRequested)
            .overlay {
                if showCompose {
                    PublishMenu { showCompose = false }
                        .environment(auth)
                        .transition(.identity)
                }
            }
            .onChange(of: showCompose) { _, visible in
                if !visible { resolveCourseShortcut() }
            }
            .fullScreenCover(isPresented: Binding(
                get: { auth.loginRequested },
                set: { auth.loginRequested = $0 }
            ), onDismiss: finishLogin) {
                LoginView()
                    .environment(auth)
            }
            .tint(UniColor.blue)
            .task(id:"\(inboxKey):\(scenePhase == .active)") {
                if scenePhase == .active { await ActivityDiaryChange.refresh(auth) }
            }
            .task(id: identityKey) { await synchronizeIdentity() }
            // Presenting an independent full-screen conversation can hide
            // this root without changing scene or account. Keep its socket.
            .onAppear { updates.synchronize(auth: auth, active: scenePhase == .active) }
            .onDisappear {
                if scenePhase != .active || !auth.isAuthenticated || auth.isSessionRecoveryPending {
                    updates.stop()
                }
            }
    }

    @MainActor
    private func synchronizeIdentity() async {
        let userID = auth.profile?.id
        if !auth.isSessionRecoveryPending && !auth.isRestoring {
            CourseAlerts.shared.activate(owner:userID,school:auth.profile?.schoolId)
        }
        if let userID {
            if let previous = lastVerifiedUserID, previous != userID { clearPrivatePresentation() }
            lastVerifiedUserID = userID
        } else if !auth.isSessionRecoveryPending {
            clearPrivatePresentation()
            lastVerifiedUserID = nil
        }
        if !auth.isAuthenticated, !auth.isSessionRecoveryPending, tab == .profile || tab == .messages {
            tab = .home
        }
        if auth.isAuthenticated, auth.profile?.onboardingCompleted == false {
            auth.loginRequested = true
        }
        if pendingCheckin != nil, !auth.isAuthenticated, !auth.isSessionRecoveryPending, !auth.loginRequested {
            auth.requireLogin()
        }
        if !auth.isSessionRecoveryPending {
            // Let the system dispatch launch URLs and notification taps before the optional start page.
            await Task.yield()
            guard !Task.isCancelled else { return }
            resolveCourseShortcut()
        }
        updates.synchronize(auth:auth, active:scenePhase == .active)
        await refreshPushRegistration()
    }

    private var routedPages: some View {
        sessionPages
            .onReceive(NotificationCenter.default.publisher(for: .unipoPushToken)) { note in
                guard auth.isAuthenticated, let token = note.object as? String else { return }
                let revision = auth.authenticationRevision
                Task {
                    guard auth.isAuthenticated, revision == auth.authenticationRevision else { return }
                    _ = try? await APIClient.shared.registerPushToken(token)
                }
            }
            .fullScreenCover(item: $routed, onDismiss: resolveCourseShortcut) { intent in intent.destination.environment(auth) }
            .onReceive(NotificationCenter.default.publisher(for: CourseShortcut.notification)) { _ in
                LaunchNoticeInbox.shared.discard()
                resolveCourseShortcut()
            }
            .onOpenURL { handleLink($0) }
            .fullScreenCover(item: checkinPresentation, onDismiss: resolveCourseShortcut) { target in
                CheckinSheet(target: target).environment(auth)
            }
    }

    private var checkinPresentation: Binding<CheckinTarget?> {
        Binding(get: {
            guard profileReady, !auth.loginRequested, routed == nil, !showCompose, !presentGrowth else { return nil }
            return pendingCheckin
        }, set: { pendingCheckin = $0 })
    }

    @MainActor
    private func handleLink(_ url: URL) {
        if let link = CardEnvironment.open(url.absoluteString) ?? CampusLink(url: url) {
            claimExplicitNavigation()
            routed = .link(link)
            return
        }
        // 系统相机扫现场二维码会打开 unipo://checkin?...，直接进入签到。
        guard let link = CheckinLink(url: url) else { return }
        claimExplicitNavigation()
        if routed == .link(.tool("schedule")) { routed = nil }
        pendingCheckin = CheckinTarget(activityID: link.activityID, token: link.token)
        if !auth.isAuthenticated && !auth.isSessionRecoveryPending && !auth.loginRequested { auth.requireLogin() }
    }

    public var body: some View {
        #if DEBUG && UNIPO_PERSONAL
        if auth.trialReadFailed, auth.session == nil, TrialEnvironment.shared.offline {
            NavigationStack { TrialPicker() }
                .uniDismissKeyboardFirst()
                .preferredColorScheme(appearance.preferredScheme)
        } else {
            activePages
        }
        #else
        activePages
        #endif
    }

    private var activePages: some View {
        routedPages
            .uniDismissKeyboardFirst()
            .modifier(DutyLetterHost(blocked: showCompose || presentGrowth || routed != nil ||
                                      pendingCheckin != nil || threadOpen))
            .environment(\.uniMenuViewer, inboxKey)
            .onReceive(NotificationCenter.default.publisher(for: .unipoOpenCourse)) { _ in resolveCourseShortcut() }
            .onReceive(NotificationCenter.default.publisher(for: .unipoOpenConversation)) { _ in resolveCourseShortcut() }
            .task(id: "\(inboxKey):\(scenePhase == .active)") {
                if scenePhase == .active { await pollUnread() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoNotificationsRead)) { _ in
                Task { await refreshUnread() }
            }
            .onChange(of: tab) { _, current in
                if current != .messages { pendingConversationId = nil }
                Task { await refreshUnread() }
            }
            .task {
                #if DEBUG && !UNIPO_PERSONAL
                // 调试登录：xcrun simctl launch booted com.unipo.app -email a@b.com -password xxx
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-logout") {
                    await auth.logout()
                }
                if args.contains("-login") {
                    auth.loginRequested = true
                }
                if let ei = args.firstIndex(of: "-email"), args.indices.contains(ei + 1),
                   let pi = args.firstIndex(of: "-password"), args.indices.contains(pi + 1) {
                    await auth.login(email: args[ei + 1], password: args[pi + 1])
                }
                #endif
            }
    }

    @ViewBuilder private var rootTabs: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            systemTabs
        } else {
            legacyTabs
        }
        #else
        legacyTabs
        #endif
    }

    #if compiler(>=6.2)
    // Keep one visible system tab bar for the whole session. The system draws
    // the glass, moves the selection, tracks swipes and adapts to accessibility.
    // Publishing is an action. Its value is never persisted as a reading tab.
    @available(iOS 26.0, *)
    private var systemTabs: some View {
        TabView(selection: systemSelection) {
            Tab("校园", systemImage: "house", value: AppTab.home.rawValue) {
                systemPage { HomeView(systemUnread: systemUnread) }
                    .environment(\.campusFeedVisible, contentVisible && tab == .home)
                    .environment(\.campusContentVisible, contentVisible && tab == .home)
            }
            Tab("探索", systemImage: "safari", value: AppTab.explore.rawValue) {
                systemPage { ExploreView() }
                    .environment(\.campusContentVisible, contentVisible && tab == .explore)
            }
            Tab("发布", systemImage: "plus.circle", value: Self.composeAction) {
                Color.clear.accessibilityHidden(true)
            }
            Tab("消息", systemImage: "bubble.left.and.bubble.right", value: AppTab.messages.rawValue) {
                inbox(conversationLaunch)
                    .id("\(inboxKey):\(conversationLaunch)")
                    .environment(\.campusContentVisible, contentVisible && tab == .messages)
                    .toolbar(threadOpen ? .hidden : .automatic, for: .tabBar)
            }
            .badge(messageBadge)
            Tab("我的", systemImage: "person", value: AppTab.profile.rawValue) {
                systemPage { ProfileView() }.id(identityKey)
                    .environment(\.campusContentVisible, contentVisible && tab == .profile)
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(.never)
        .tint(UniColor.link)
    }

    private static let composeAction = -1
    private var messageBadge: Text? {
        guard profileReady, unreadCount > 0 else { return nil }
        return Text(verbatim: unreadCount > 99 ? "99+" : String(unreadCount))
    }

    private var systemSelection: Binding<Int> {
        Binding(get: { tab.rawValue }, set: { value in
            if value == Self.composeAction {
                requestDockAction(nil)
                return
            }
            guard let target = AppTab(rawValue: value) else { return }
            if !profileReady && (target == .profile || target == .messages) {
                requestDockAction(target)
                return
            }
            claimExplicitNavigation()
            if tab == target {
                NotificationCenter.default.post(name: .campusRepeatTab, object: target.rawValue)
            } else {
                tab = target
            }
        })
    }

    private func systemPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
        }
    }
    #endif

    // iOS 17 and 18 keep the UIKit fallback so authenticated tabs and the
    // middle action can also be intercepted on the older toolchain.
    private var legacyTabs: some View {
        TabView(selection:$tab) {
            tabRoot { HomeView(systemUnread:systemUnread) }
                .environment(\.campusFeedVisible, contentVisible && tab == .home)
                .environment(\.campusContentVisible, contentVisible && tab == .home)
                .tag(AppTab.home).toolbar(.hidden,for:.tabBar)
            tabRoot { ExploreView() }
                .environment(\.campusContentVisible, contentVisible && tab == .explore)
                .tag(AppTab.explore).toolbar(.hidden,for:.tabBar)
            withDock { inbox(conversationLaunch) }
                .id("\(inboxKey):\(conversationLaunch)")
                .environment(\.campusContentVisible, contentVisible && tab == .messages)
                .tag(AppTab.messages).toolbar(.hidden,for:.tabBar)
            tabRoot { ProfileView() }.id(identityKey)
                .environment(\.campusContentVisible, contentVisible && tab == .profile)
                .tag(AppTab.profile).toolbar(.hidden,for:.tabBar)
        }
    }

    private var campusPages: some View {
        VStack(spacing:0) {
            if (showRecoveryProgress && auth.isRestoring) || auth.recoveryError != nil {
                sessionRecoveryNotice.transition(still ? .identity : .opacity)
            }
            rootTabs
            .id(accountGeneration)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .task(id:auth.isRestoring) {
            showRecoveryProgress = false
            guard auth.isRestoring else { return }
            do { try await Task.sleep(for:.milliseconds(230)) } catch { return }
            guard !Task.isCancelled, auth.isRestoring else { return }
            withAnimation(still ? nil : UniMotion.feedback) { showRecoveryProgress = true }
        }
    }

    private func inbox(_ launch: UUID) -> some View {
        InboxView(initialConversationId:pendingConversationId, reactions:reactionUnread, alerts:systemUnread,
                  groups:groupCounter, newFollowers:newFollowers, onThreadChange:{ open in
            guard launch == conversationLaunch, tab == .messages else { return }
            threadOpen = open
        })
        .onAppear {
            // The child owns this request in @State now. Consuming it must not recreate the stack.
            if launch == conversationLaunch, pendingConversationId != nil {
                pendingConversationId = nil
                resolveCourseShortcut()
            }
        }
    }

    @MainActor private func requestDockAction(_ target: AppTab?) {
        // Calling requireLogin during startup cancels the in-flight restore. Preserve the last tap.
        claimExplicitNavigation()
        pendingTab = target
        pendingPublish = target == nil
        if profileReady { finishLogin() }
        else if !auth.isRestoring && !auth.loginRequested { auth.requireLogin() }
    }

    @MainActor private func finishLogin() {
        if profileReady {
            if let target = pendingTab { tab = target }
            if pendingPublish { showCompose = true }
        } else {
            pendingCheckin = nil
        }
        pendingTab = nil
        pendingPublish = false
        resolveCourseShortcut()
    }

    @MainActor private func claimExplicitNavigation() {
        initialRouteResolved = true
        pendingTab = nil
        pendingPublish = false
        pendingCheckin = nil
        CourseShortcut.shared.consume()
        LaunchNoticeInbox.shared.discard()
    }

    @MainActor private func resolveCourseShortcut() {
        let recovering = auth.isSessionRecoveryPending
        let ready = scenePhase == .active && !auth.loginRequested && auth.profile?.onboardingCompleted != false &&
            !showCompose && !presentGrowth && pendingCheckin == nil && pendingConversationId == nil
        let shortcut = CourseShortcut.shared
        if let notice = LaunchNoticeInbox.shared.take(viewer: auth.profile?.id, recovering: recovering,
                ready: ready && (routed == nil || routed == .link(.tool("schedule")))) {
            if case .lesson(let ticket) = notice {
                let owner = auth.profile?.id
                let term = ToolLibrary(owner:owner).shelf.timetable?.current
                guard ticket.current(owner:owner,school:auth.profile?.schoolId,term:term) else { return }
            }
            if case .diary(let ticket) = notice {
                guard let file = AgendaReminderFile(auth), ticket.current(file:file) else { return }
            }
            initialRouteResolved = true
            shortcut.consume()
            switch notice {
            case .course(_, let destination):
                routed = .link(.tool(destination))
            case .lesson:
                routed = .link(.tool("schedule"))
            case .diary:
                routed = .link(.tool("calendar"))
            case .conversation(let id):
                routed = nil
                pendingConversationId = id
                threadOpen = false
                conversationLaunch = UUID()
                tab = .messages
            }
            return
        }
        guard ready, !recovering else { return }
        if routed == .link(.tool("schedule")) {
            initialRouteResolved = true
            shortcut.consume()
            return
        }
        guard routed == nil else { return }
        let start = !initialRouteResolved
        initialRouteResolved = true
        let prefs = CoursePreferences(base:AppConfig.apiBaseURL,owner:auth.profile?.id)
        guard shortcut.requested || (start && prefs.showOnLaunch && tab == .home) else { return }
        routed = .link(.tool("schedule"))
        shortcut.consume()
    }

    /// 弱网或推送不可用时，前台定期补齐群和私信变动。
    private func pollUnread() async {
        guard auth.isAuthenticated else { await refreshUnread(); return }
        while !Task.isCancelled {
            await refreshUnread()
            do { try await Task.sleep(for:.seconds(30)) } catch { return }
            guard scenePhase == .active, auth.isAuthenticated, !Task.isCancelled else { return }
            NotificationCenter.default.post(name:.campusDirectChanged,object:nil)
            NotificationCenter.default.post(name:.campusRoomsChanged,object:nil)
        }
    }

    private func refreshUnread() async {
        guard scenePhase == .active, !Task.isCancelled else { return }
        let viewer = TeamViewer(auth)
        let request = UUID()
        unreadRequest = request
        guard viewer.user != nil else { resetUnread(); return }
        async let messages = try? APIClient.shared.unreadCount()
        async let notices = try? APIClient.shared.notificationUnreadCount()
        async let reactions = try? APIClient.shared.interactionUnreadCount()
        async let groups = try? APIClient.shared.groupCounter()
        async let followers = try? APIClient.shared.newFollowerCount()
        let (direct, alerts, feedback, rooms, fans) = await (messages, notices, reactions, groups, followers)
        guard scenePhase == .active, !Task.isCancelled, TeamViewer(auth) == viewer,
              request == unreadRequest else { return }
        if let feedback { reactionUnread = feedback }
        if let direct { messageUnread = direct }
        if let alerts { systemUnread = alerts }
        if let rooms { groupCounter = rooms }
        if let fans { newFollowers = fans }
        unreadCount = messageUnread + systemUnread + reactionUnread + groupCounter.total + newFollowers
    }

    // 读取权限不会弹出系统授权窗。拒绝后的解绑只作用于本台设备。
    @MainActor
    private func refreshPushRegistration() async {
        #if DEBUG && UNIPO_PERSONAL
        if auth.usingTrialCampus { return }
        #endif
        guard auth.isAuthenticated else { return }
        let revision = auth.authenticationRevision
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard auth.isAuthenticated, revision == auth.authenticationRevision, !Task.isCancelled else { return }
        switch status {
        case .authorized, .provisional, .ephemeral:
            UIApplication.shared.registerForRemoteNotifications()
        case .denied:
            _ = try? await APIClient.shared.disableDevicePush()
        default: break
        }
    }

    private func resetUnread() {
        unreadRequest = UUID()
        groupCounter = .empty
        unreadCount = 0
        systemUnread = 0
        reactionUnread = 0
        messageUnread = 0
        newFollowers = 0
    }

    private func clearPrivatePresentation() {
        if tab == .messages { tab = .home }
        resetUnread()
        showCompose = false
        if lastVerifiedUserID != nil {
            LaunchNoticeInbox.shared.discard()
            accountGeneration &+= 1
            presentGrowth = false
            pendingCheckin = nil
            routed = nil
            pendingTab = nil
            pendingPublish = false
        }
        pendingConversationId = nil
        conversationLaunch = UUID()
        threadOpen = false
        updates.stop()
    }

    private var dockVisible: Bool { !(tab == .messages && threadOpen) }

    private var sessionRecoveryNotice: some View {
        HStack(spacing: 12) {
            if auth.isRestoring {
                UniBusy().tint(UniColor.blue)
                Text("正在确认登录状态…").uniFont(12, weight: .semibold)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(UniColor.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("登录状态需要确认").uniFont(12, weight: .semibold)
                    Text(auth.recoveryError ?? "请稍后重试")
                        .uniFont(11).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("重试") { Task { await auth.restore() } }
                    .uniFont(12, weight: .semibold).foregroundStyle(UniColor.blue)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("session.recovery.retry")
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(UniColor.ink)
        .padding(.horizontal, 18).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UniColor.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.recovery")
    }
}
