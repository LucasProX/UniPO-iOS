import SwiftUI
import UniPOCore
import UniPOUI

struct ProfileView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var achievement: AchievementView?
    @State private var destination: CampusDestination?
    @State private var area: PersonalArea?
    @State private var reward=0
    @State private var passportTick=0
    @State private var loadIssue = false
    @State private var activityList: ActivityListTab?
    @State private var showWallet = false
    @State private var showingPass = false
    @State private var scanAfterPass: String?
    @State private var scanningContact = false
    @Environment(\.scenePhase) private var phase
    @State private var workload = DeskLoads()
    @State private var duty: DeskLoads.Route?
    @State private var dutyCover: DeskLoads.Route?
    @State private var accessRefresh = 0
    @State private var accessScope: String?
    @State private var accessSerial = UUID()
    @State private var organizer: ActivityOrganizerProfile?
    @State private var capabilities: Capabilities?
    /// 主页称号（F15），在成长页的徽章详情里选。
    @State private var title: AchievementBadgeView?
    @State private var isLoading = true
    @State private var loadGeneration = 0
    @State private var showSettings = false
    @State private var showEditProfile = false
    @State private var showDeleteConfirm = false

    private var scope: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    var body: some View {
        profileBody
            .modifier(accessWatch)
            .uniNavigationDestination(isPresented: areaPresented) {
                if let area {
                    personalPage(area)
                        .environment(auth)
                        .modifier(accessWatch)
                        .toolbar(.visible, for: .navigationBar)
                        .toolbar(.hidden, for: .tabBar)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .uniNavigationDestination(isPresented: dutyPresented) {
                if let duty {
                    DutyTarget(destination:duty, organizer:organizer)
                        .environment(auth)
                        .modifier(accessWatch)
                        .toolbar(.visible, for: .navigationBar)
                        .toolbar(.hidden, for: .tabBar)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .fullScreenCover(item:$dutyCover,onDismiss:{ accessRefresh &+= 1 }) { action in
                DutyTarget(destination:action, organizer:organizer).environment(auth)
            }
            .campusPage($destination, onReturn: { Task { await load() } })
    }

    // The navigation stack writes false after a completed system back gesture.
    // A push into a deeper detail must not reset the parent page or its drafts.
    private var areaPresented: Binding<Bool> {
        Binding(get:{ area != nil },set:{ shown in
            guard !shown, area != nil else { return }
            area = nil
            passportTick &+= 1
            accessRefresh &+= 1
        })
    }

    private var dutyPresented: Binding<Bool> {
        Binding(get:{ duty != nil },set:{ shown in
            guard !shown, duty != nil else { return }
            duty = nil
            accessRefresh &+= 1
        })
    }

    private func openDuty(_ action: DeskLoads.Route) {
        switch action {
        case .letters, .applications: duty = action
        case .event, .publish: dutyCover = action
        }
    }

    @ViewBuilder private func personalPage(_ target: PersonalArea) -> some View {
        switch target {
        case .passport: SocialPassportView(initialReward:reward)
        case .contacts: CampusGate { StudentDirectory() }
        case .drafts: ProfileDrafts()
        case .help: CampusGate { HelpDesk(mode: "mine") }
        case .history: CampusGate { VisitHistoryView() }
        case .positions: CampusGate { StudentTeamsView(changed:loadAccess) }
        case .posts: ProfileCollection(start:.mine)
        case .saved: ProfileCollection(start:.saved)
        case .year: CampusGate { CampusYearView() }
        case .journal: StudyHome(page:.journal(nil))
        case .organize:
            ProfileServices(organizer:organizer,capabilities:capabilities,workload:workload,accessWatch:accessWatch)
        }
    }

    // SwiftUI suspends the source page's tasks after a push. The visible destination
    // continues the same checks against this profile's identity and request serial.
    private var accessWatch: ProfileAccessWatch {
        let identity = scope
        return ProfileAccessWatch(scope:identity, refresh:accessRefresh, expiration:capabilities?.nextTeamExpiry,
            resume:{ active in
                guard scope == identity else { return }
                accessSerial = UUID()
                if accessScope != identity || !active {
                    organizer = nil
                    capabilities = nil
                    workload = DeskLoads()
                }
                accessScope = active ? identity : nil
            }, reload:{
                guard scope == identity else { return }
                await loadAccess()
            }, expire:{ end in
                guard scope == identity, end == capabilities?.nextTeamExpiry else { return }
                capabilities = capabilities?.withCurrentTeams(atSchool:auth.profile?.schoolId)
            })
    }

    private var profileBody: some View {
        GeometryReader { viewport in
            let top = viewport.safeAreaInsets.top
            ScrollView {
                if let profile = auth.profile {
                    VStack(spacing: 0) {
                        hero(profile, topInset: top)
                        profileActions(profile)
                    }
                    .padding(.bottom, 28)
                }
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .top) {
                if top > 0 {
                    ProfileStatusShade(height: top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // The photograph can extend under the clock. Keep controls within
            // the measured safe area and leave the system tab bar inset alone.
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(UniColor.paper.ignoresSafeArea())
        .refreshable { await loadAccess(); await load() }
        .task(id:"\(scope):\(passportTick)") {
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoTitleChanged)) { note in
            title = note.object as? AchievementBadgeView
        }
        .uniNavigationDestination(item: $activityList) { item in
            ActivityListView(initialTab: item.id, pushed: true).environment(auth)
                .toolbar(.visible, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
        }
        .fullScreenCover(isPresented: $showWallet) { WalletScreen().environment(auth) }
        .fullScreenCover(isPresented: $showingPass, onDismiss: {
            defer { scanAfterPass = nil }
            if phase == .active, auth.isAuthenticated, scanAfterPass == scope { scanningContact = true }
        }) {
            IntroductionPassCard { scan in
                if scan { scanAfterPass = scope }
                setPass(false)
            }
            .environment(auth)
            .presentationBackground(.clear)
        }
        .uniNavigationDestination(isPresented: $scanningContact) {
            CampusScanner(friendOnly: true)
                .environment(auth)
                .toolbar(.visible, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
        }
        .onChange(of:scope) { _,_ in
            title=nil
            achievement=nil
            duty=nil
            dutyCover=nil
            area=nil
            destination=nil
            activityList=nil
            showWallet=false
            scanAfterPass=nil
            scanningContact=false
            showingPass=false
            showDeleteConfirm=false
            showSettings=false
            // A school change refreshes private lists. The editor is owned by the account.
        }
        .onChange(of:auth.authenticationRevision) { _,_ in showEditProfile=false }
        .uniNavigationDestination(isPresented: $showSettings) { settingsScreen.toolbar(.hidden, for: .tabBar) }
        .onChange(of: showSettings) { _, open in
            if !open { showDeleteConfirm = false }
        }
        .uniNavigationDestination(isPresented: $showEditProfile) {
            Group {
                if let profile = auth.profile { EditProfileView(profile: profile).id(profile.id) }
                else { UniFeedback("请重新登录", systemImage: "person.crop.circle") }
            }
            .environment(auth)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        }
    }

    // MARK: - Personal space

    private var stacked: Bool { dynamicTypeSize >= .xxLarge }

    private func hero(_ profile: UserProfile, topInset: CGFloat) -> some View {
        let portrait = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                               : AnyLayout(HStackLayout(alignment: .top, spacing: 15))
        return VStack(alignment: .leading, spacing: 0) {
            // Photos keep their real colour. Put text on the solid surface, so
            // the person's chosen image never determines name or badge contrast.
            PersonalCover(url: profile.backgroundUrl)
                .overlay(alignment: .top) { topBar.padding(.top, topInset) }
            VStack(alignment: .leading, spacing: 0) {
                portrait {
                    avatar(profile).padding(.top, -34)
                    identity(profile).padding(.top, stacked ? 0 : 3)
                }
                if let bio = profile.bio?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                    Text(bio).uniFont(15).foregroundStyle(UniColor.inkSoft)
                        .lineSpacing(3).lineLimit(stacked ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                if let education = educationLine(profile) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "graduationcap").uniFont(12, weight: .medium)
                            .accessibilityHidden(true)
                        Text(education).uniFont(12, weight: .medium)
                            .lineSpacing(3).lineLimit(stacked ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(UniColor.tertiary).padding(.top, 8)
                }
                if let title { BadgeTitleChip(badge: title).padding(.top, 7) }
                if let details = details(profile) {
                    Text(details).uniFont(12).foregroundStyle(UniColor.secondary).padding(.top, 7)
                }
                library.padding(.top, 12)
            }
            .padding(.horizontal, 20).padding(.bottom, 15)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(UniColor.surface, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
            .padding(.top, -18)
        }
    }

    private func setPass(_ shown: Bool) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { showingPass = shown }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            #if DEBUG && UNIPO_PERSONAL
            if auth.usingTrialCampus {
                TrialEntryButton().padding(.horizontal, 12).modifier(CoverControl())
            }
            #endif
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Button { setPass(true) } label: {
                    Image(systemName: "qrcode").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("我的名片码")
                .accessibilityIdentifier("profile.qr")
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape").frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }.accessibilityLabel("设置")
            }
            .padding(.horizontal, 3).modifier(CoverControl())
        }
        .padding(.horizontal, 16).padding(.top, 10)
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(UniColor.ink)
        .buttonStyle(TactileButton())
    }

    private func avatar(_ profile: UserProfile) -> some View {
        Button { showEditProfile = true } label: {
            UniAvatar(url: profile.avatarUrl, name: profile.nickname, size: 86, shape: .circle)
                .overlay(Circle().strokeBorder(UniColor.surface, lineWidth: 3.5))
        }.buttonStyle(TactileButton()).accessibilityLabel("更换头像")
    }

    private func identity(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: -6) {
            HStack(spacing: 0) {
                Text(profile.nickname)
                    .uniFont(24, weight: .semibold).tracking(-0.4)
                    .foregroundStyle(UniColor.ink).lineLimit(stacked ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                StudentMarks(uid: profile.publicUid, level: true, inlineRole: true)
                    .layoutPriority(1)
                    .padding(.leading, 5)
                Button { showEditProfile = true } label: {
                    ServiceGlyph(.pencil, size: 17)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(UniColor.inkSoft)
                .accessibilityLabel("编辑资料").accessibilityIdentifier("profile.edit")
            }
            // Marks start empty. Attach their task to the persistent name row.
            .studentPlates([profile.publicUid])
            .id("\(scope)-\(passportTick)")
            HStack(spacing: 0) {
                Text("UID \(profile.publicUid)")
                    .uniFont(12, weight: .medium, design: .monospaced)
                    .foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
    }

    private func educationLine(_ profile: UserProfile) -> String? {
        let options = [CampusStudyYear.ownerGrade(profile, at: Date()), profile.college, profile.major]
        let parts = options.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains("未设置") }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    private func details(_ profile: UserProfile) -> String? {
        var parts: [String] = []
        if profile.showGender != false, let gender = profile.gender, !gender.isEmpty {
            parts.append(gender == "female" ? "女" : gender == "male" ? "男" : "其他")
        }
        if profile.showAge != false, let age = age(profile) { parts.append("\(age) 岁") }
        if let zodiac = profile.zodiac, !zodiac.isEmpty { parts.append(zodiac) }
        if let mbti = profile.mbti, !mbti.isEmpty { parts.append(mbti) }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    @MainActor private func loadAccess() async {
        let scope = auth.authenticationRevision
        let school = auth.profile?.schoolId
        guard phase == .active, auth.isAuthenticated else { return }
        let token = UUID()
        accessSerial = token
        let permissions = try? await APIClient.shared.capabilities().withCurrentTeams(atSchool:school)
        guard token == accessSerial, scope == auth.authenticationRevision, school == auth.profile?.schoolId,
              phase == .active, !Task.isCancelled else { return }
        if capabilities != permissions || permissions?.hasDesk != true {
            // Scope changes can remove one job without removing all other jobs.
            organizer = nil
            workload = DeskLoads()
            duty = nil
            dutyCover = nil
        }
        capabilities = permissions
        guard let permissions, permissions.hasDesk else { return }
        async let latest = APIClient.shared.deskLoads(for:permissions,school:school)
        async let organization: ActivityOrganizerProfile? = permissions.has("activity.publish") || permissions.platformRole == "ADMIN" ?
            try? APIClient.shared.activityOrganizerProfile() : nil
        let results = await (latest,organization)
        guard token == accessSerial, scope == auth.authenticationRevision, school == auth.profile?.schoolId,
              phase == .active, !Task.isCancelled else { return }
        organizer = results.1
        workload = results.0
    }

    // MARK: - Shortcuts and responsibilities

    private func profileActions(_ profile: UserProfile) -> some View {
        let access = phase == .active && accessScope == scope ? capabilities : nil
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                if let access, access.hasDesk {
                    DutyEntry(access: access, workload: workload, open: { area = .organize }, jump: openDuty)
                    separator
                }
                if let count = access?.positionInvites, count > 0 {
                    invitation(count)
                    separator
                }
                shortcuts.padding(.vertical, 10)
            }
            .padding(.horizontal, 14)
            .uniGroupedSurface()

            PassportEntry { gain in reward = gain; area = .passport }
                .id("\(scope)-\(passportTick)")
                .uniGroupedSurface()

            personalServices(profile)
            groupLinks {
                if access?.hasDesk != true {
                    footer("校园共建", icon: .school, hint: "我的投稿与身份申请") { area = .organize }
                }
                footer("安全中心", icon: .shield, hint: "举报与申诉") { destination = .reports }
            }
            .padding(.horizontal, 16)
            .uniGroupedSurface()
            if loadIssue {
                Button { Task { await load() } } label: {
                    Label("部分资料未能更新，点击重试", systemImage: "arrow.clockwise")
                        .font(.footnote).frame(maxWidth: .infinity, minHeight: 44)
                }.disabled(isLoading)
            }
        }
        .foregroundStyle(UniColor.ink)
        .padding(.horizontal, 14).padding(.top, 12)
        .frame(maxWidth: 700)
    }

    @ViewBuilder private func personalServices(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("校园生活").uniFont(17, weight: .semibold)
                .padding(.top, 16).padding(.bottom, 8)
            marketplace
            groupLinks {
                service("同校联系人", icon: .people) { area = .contacts }
                service("我的圈子", icon: .circles) { destination = .myCircles }
                service("校园互助", icon: .help) { area = .help }
            }.padding(.vertical, 9)
        }
        .padding(.horizontal, 14)
        .uniGroupedSurface()

        VStack(alignment: .leading, spacing: 0) {
            Button { destination = .growth } label: {
                ProfileGrowthCard(user: profile, value: achievement)
                    .foregroundStyle(UniColor.ink)
                    .padding(.horizontal, -14)
            }.buttonStyle(TactileButton(scale: 0.985)).padding(.top, 5)
            groupLinks {
                service("成长档案", icon: .book) { area = .journal }
                service("校园足迹", icon: .route) { area = .year }
                service("金币与流水", icon: .wallet) { showWallet = true }
            }.padding(.bottom, 10)
        }
        .padding(.horizontal, 14)
        .uniGroupedSurface()
    }

    private var separator: some View {
        UniInsetRule()
    }

    private var library: some View {
        groupLinks {
            libraryButton("我的收藏", art: .bookmark) { area = .saved }
            if !stacked { Rectangle().fill(UniColor.mist).frame(width: 1, height: 20) }
            libraryButton("浏览历史", art: .history) { area = .history }
        }
        .padding(.horizontal, stacked ? 14 : 0)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func libraryButton(_ name: String, art: ServiceMark, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ServiceGlyph(art, size: 21, ink: UniColor.link)
                Text(name).uniFont(15, weight: .semibold).foregroundStyle(UniColor.ink)
                if stacked {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward").font(.caption.weight(.medium))
                        .foregroundStyle(UniColor.tertiary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .buttonStyle(TactileButton(scale: 0.97))
    }

    private func invitation(_ count: Int) -> some View {
        Button { area = .positions } label: {
            HStack(spacing: 11) {
                ServiceGlyph(.mail, size: 22, ink: UniColor.link)
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                     : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text("任职邀请").uniFont(15, weight: .semibold)
                    if !stacked { Spacer(minLength: 0) }
                    Text("\(count) 份待确认").uniFont(13, weight: .medium)
                        .monospacedDigit().foregroundStyle(UniColor.link)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(UniColor.link.opacity(0.07), in: Capsule())
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold)).foregroundStyle(UniColor.secondary)
            }
            .padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("任职邀请").accessibilityValue("\(count) 份待确认")
        .buttonStyle(TactileButton(scale: 0.985))
    }

    private var shortcuts: some View {
        let columns = dynamicTypeSize >= .accessibility3 ? 1 : stacked ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 10) {
            shortcut("我的 PO", art: .posts) { area = .posts }
            shortcut("草稿箱", art: .pencil) { area = .drafts }
            shortcut("我的活动", art: .ticket) { activityList = ActivityListTab(id: "upcoming") }
            shortcut("日程", art: .date) { destination = .link(.tool("calendar")) }
        }
    }

    private func shortcut(_ name: String, art: ServiceMark, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Group {
                    if art == .date { PersonalDayMark() }
                    else { ServiceGlyph(art, size: 24) }
                }
                .frame(width: 40, height: 37)
                .background(UniColor.link.opacity(0.065),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(name).uniFont(13, weight: .medium).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 64).contentShape(Rectangle())
        }.buttonStyle(TactileButton(scale: 0.96)).accessibilityLabel(name)
    }

    private var marketplace: some View {
        groupLinks {
            marketLink("闲置管理", note: "发布与管理", art: .market) { destination = .exchange }
            if !stacked { Rectangle().fill(UniColor.mist).frame(width: 1, height: 27) }
            marketLink("闲置咨询", note: "相关私信", art: .jobs) { destination = .marketInquiries }
        }
        .padding(.vertical, 2)
    }

    private func marketLink(_ title: String, note: String, art: ServiceMark, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(art == .market ? "service_market" : "tool_jobs")
                    .renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 36, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).uniFont(15, weight: .semibold)
                    Text(note).uniFont(12).foregroundStyle(UniColor.secondary)
                }.fixedSize(horizontal: false, vertical: true)
                if stacked { Spacer(minLength: 0) }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.975))
    }

    private func groupLinks<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 0))
        let links = content()
        return layout { links }
    }

    private func service(_ name: String, icon: ServiceMark, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let layout = stacked ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 7))
            layout {
                ServiceGlyph(icon, size: 22)
                Text(name).uniFont(13, weight: .medium)
                if stacked { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, minHeight: stacked ? 48 : 65).contentShape(Rectangle())
        }.buttonStyle(TactileButton(scale: 0.97))
    }

    private func footer(_ label: String, icon: ServiceMark, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ServiceGlyph(icon, size: 18)
                Text(label).uniFont(14, weight: .medium).foregroundStyle(UniColor.secondary)
            }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: stacked ? .leading : .center)
                .contentShape(Rectangle())
        }.buttonStyle(TactileButton()).accessibilityHint(hint)
    }

    // MARK: - Settings

    private var settingsScreen: some View {
        SettingsView(
            onDeleteAccount: { showDeleteConfirm = true },
            onLogout: {
                showSettings = false
                Task { await auth.logout() }
            }
        )
        .environment(auth)
        .uniAlert("注销账号", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认注销", role: .destructive) {
                guard let owner = auth.profile?.id else { return }
                let revision = auth.authenticationRevision
                Task {
                    guard revision == auth.authenticationRevision, owner == auth.profile?.id else { return }
                    if await auth.deleteAccount() { ToolLibrary(owner: owner).clear() }
                }
            }
        } message: {
            Text("注销后账号会被停用、个人资料会被匿名化，且无法恢复。确定继续吗？")
        }
    }

    @MainActor private func load() async {
        loadGeneration += 1
        let generation=loadGeneration
        let identity=scope
        guard let initial=auth.profile else { return }
        isLoading=true
        defer { if generation == loadGeneration { isLoading=false } }
        async let profileTask = try? APIClient.shared.me()
        async let achievementTask = try? APIClient.shared.achievements()
        let (latest,rewards) = await (profileTask,achievementTask)
        guard generation == loadGeneration, scope == identity, !Task.isCancelled else { return }
        if auth.profile == initial, let latest, latest.id == initial.id { auth.applyProfile(latest) }
        loadIssue = latest == nil || rewards == nil
        if let rewards {
            title=rewards.title
            achievement=rewards
        }
    }

    private func age(_ profile: UserProfile) -> Int? {
        guard let year = profile.birthYear else { return nil }
        return max(0, Calendar.current.component(.year, from: Date()) - year)
    }

}

// Keep the system clock legible over any cover and over scrolled content.
private struct ProfileStatusShade: View {
    let height: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if opaque || contrast == .increased {
            UniColor.surface.frame(height: height)
        } else {
            LinearGradient(stops: [
                .init(color: UniColor.surface.opacity(0.80), location: 0),
                .init(color: UniColor.surface.opacity(0.68), location: 0.65),
                .init(color: UniColor.surface.opacity(0), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: height + 8)
        }
    }
}

// The backdrop stays at the top instead of stretching when a bio or an accessibility
// font adds lines. ProfileBackdrop keeps the same crop and reduced-motion handling as
// the public profile, including the campus fallback for inaccessible photos.
private struct PersonalCover: View {
    let url: String?

    var body: some View {
        Color.clear
            .aspectRatio(BannerFrame.Format.profile.aspect, contentMode: .fit)
            .frame(maxWidth: .infinity, minHeight: 138, maxHeight: 220)
            .overlay { ProfileBackdrop(url: url, preview: true) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A solid surface keeps the two over-photo controls legible against any cover.
private struct CoverControl: ViewModifier {
    func body(content: Content) -> some View {
        content.softActionSurface(radius: 15)
    }
}

/// Unlike a static illustration, the date follows the campus time zone.
private struct PersonalDayMark: View {
    var body: some View {
        TimelineView(.everyMinute) { tick in
            ServiceGlyph(.date, size: 25, accent: .clear)
                .overlay {
                    Text(String(ActivityTime.calendar.component(.day, from: tick.date)))
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(UniColor.link).offset(y: 3.6)
                }
        }
        .accessibilityHidden(true)
    }
}
