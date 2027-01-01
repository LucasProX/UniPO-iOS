import SwiftUI
import UserNotifications
import UniPOCore
import UniPOUI

/// 「我的 → 设置」。头像和封面在同一份资料草稿中预览。
struct SettingsView: View {
    @AppStorage(CampusAppearance.key) private var appearance: CampusAppearance = .system
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced

    let onDeleteAccount: () -> Void
    let onLogout: () -> Void

    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var requestingPush = false
    @State private var pushFailure: String?
    @State private var cacheBytes = 0
    @State private var askCache = false
    @State private var clearingCache = false
    @State private var didClear = false
    @State private var askLogout = false
    @State private var savedOptions = false
    @State private var showGrowthBackground = false

    private var localPreview: Bool {
        #if DEBUG && UNIPO_PERSONAL
        auth.usingTrialCampus
        #else
        false
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let profile = auth.profile {
                    identity(profile)
                } else {
                    campusService
                }
                if let profile = auth.profile {
                    accountPreferences(profile)
                }
                appearanceSection
                localStorage
                assistance
                if auth.isAuthenticated && !localPreview { sessionActions }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 34)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(UniColor.ink)
        .buttonStyle(TactileButton(scale: 0.989))
        .tint(UniColor.link)
        .background(UniColor.paper)
        .preferredColorScheme(appearance.preferredScheme)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            refreshCacheSize()
            await refreshNotificationStatus()
        }
        .onChange(of: auth.authenticationRevision) { _, _ in
            askLogout = false
            askCache = false
            savedOptions = false
            pushFailure = nil
        }
        .onChange(of: scenePhase) { _, phase in
            // 从系统设置改完通知权限回来时刷新状态。
            if phase == .active {
                refreshCacheSize()
                Task { await refreshNotificationStatus() }
            }
        }
        .fullScreenCover(isPresented: $showGrowthBackground) {
            GrowthBackgroundSheet(profile: auth.profile) {}
                .environment(auth)
        }
    }

    private func identity(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            UniNavigationLink {
                EditProfileView(profile: profile).environment(auth)
            } label: {
                HStack(spacing: 13) {
                    UniAvatar(url: profile.avatarUrl, name: profile.nickname, size: 53, shape: .circle)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(profile.nickname).uniFont(19, weight: .semibold)
                            .foregroundStyle(UniColor.ink)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                        if !profile.publicUid.isEmpty {
                            Text("UID  \(profile.publicUid)").uniFont(12, weight: .medium, design: .monospaced)
                                .foregroundStyle(UniColor.tertiary)
                        }
                        if typeSize >= .xxLarge { editLabel }
                    }
                    Spacer(minLength: 0)
                    if typeSize < .xxLarge { editLabel }
                }
                .multilineTextAlignment(.leading)
                .padding(16).contentShape(Rectangle())
            }
            .accessibilityHint("编辑头像、昵称和主页背景")
            .accessibilityIdentifier("settings.identity")
            #if DEBUG && UNIPO_PERSONAL
            UniInsetRule(leading: 16)
            campusService
            #endif
        }
        .uniGroupedSurface()
    }

    private var editLabel: some View {
        Text("编辑资料").uniFont(13, weight: .medium)
            .foregroundStyle(UniColor.link)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(UniColor.link.opacity(0.075), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var campusService: some View {
        #if DEBUG && UNIPO_PERSONAL
        if localPreview {
            TrialEntryButton(showDetail: true)
        } else {
            Label(TrialEnvironment.shared.url.host ?? "已连接", systemImage: "network")
                .uniFont(14).foregroundStyle(UniColor.secondary).padding(16)
        }
        #endif
    }

    private func accountPreferences(_ profile: UserProfile) -> some View {
        VStack(spacing: 0) {
            UniNavigationLink {
                MessageOptionsView { savedOptions = true }
                    .environment(auth).onAppear { savedOptions = false }
            } label: {
                row("消息与订阅偏好", icon: .preferences, value: savedOptions ? "已更新" : nil)
            }
            .accessibilityIdentifier("settings.messages")
            if !localPreview {
                divider
                Button { Task { await changeNotifications() } } label: {
                    row("系统通知", icon: .bell, value: notificationLabel)
                }
                .disabled(requestingPush || notificationStatus == nil)
                if notificationStatus == .notDetermined {
                    note("关闭系统通知后，仍可以在消息页查看站内通知。")
                }
                if let pushFailure { note(pushFailure, failure: true) }
            }
            divider
            Button { showGrowthBackground = true } label: {
                row("成长背景", icon: .growth, value: profile.entryYear.map { String($0) + " 级" } ?? "未填写")
            }
            .accessibilityIdentifier("settings.education")
            divider
            UniNavigationLink { BlockedUsersView().environment(auth) } label: {
                row("黑名单", icon: .blocked)
            }
            divider
            UniNavigationLink { MyReportsView().environment(auth) } label: {
                row("我的举报", icon: .report)
            }
        }
        .uniGroupedSurface()
        .animation(reduced ? nil : UniMotion.change, value: savedOptions)
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("外观").uniFont(16, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            AppearanceSamples(current: $appearance)
                .accessibilityIdentifier("settings.appearance")
        }
        .padding(.horizontal, 16).padding(.vertical, 15)
        .uniGroupedSurface()
    }

    private var localStorage: some View {
        VStack(spacing: 0) {
            Button { askCache = true } label: {
                row("清除图片缓存", icon: .clean, value: cacheLabel)
            }
            .disabled(clearingCache)
            .uniConfirmationDialog("清除图片缓存？", isPresented: $askCache, titleVisibility: .visible) {
                Button("清除", role: .destructive) { Task { await clearCache() } }
            } message: {
                Text("将清理这台设备上所有账号共用的图片缓存。再次浏览时会重新加载，原图、草稿和工具文件不受影响。")
            }
            if didClear { note("图片缓存已清理，浏览时会重新下载。") }
        }
        .uniGroupedSurface()
    }

    private var assistance: some View {
        VStack(spacing: 0) {
            UniNavigationLink { CampusAbout() } label: {
                row("关于", icon: .about, value: AppVersion.display)
            }
            .accessibilityIdentifier("settings.about")
            divider
            UniNavigationLink { FeedbackView().environment(auth) } label: {
                row("意见反馈", icon: .mail)
            }
            divider
            UniNavigationLink { LegalDocumentView(kind: "terms", fallbackTitle: "用户协议") } label: {
                row("用户协议", icon: .posts)
            }
            divider
            UniNavigationLink { LegalDocumentView(kind: "privacy", fallbackTitle: "隐私政策") } label: {
                row("隐私政策", icon: .lock)
            }
        }
        .uniGroupedSurface()
    }

    private var sessionActions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { askLogout = true } label: { row("退出登录", icon: .signOut) }
                .uniConfirmationDialog("退出当前账号？", isPresented: $askLogout, titleVisibility: .visible) {
                    Button("退出登录", role: .destructive, action: onLogout)
                }
            divider
            Button(action: onDeleteAccount) { row("注销账号", icon: .remove) }
            note("注销后账号会被停用，个人资料会被匿名化，且无法恢复。")
        }
        .uniGroupedSurface()
    }

    private var divider: some View { UniInsetRule(leading: 51) }

    private func note(_ text: String, failure: Bool = false) -> some View {
        Text(text).uniFont(13).lineSpacing(3)
            .foregroundStyle(failure ? UniColor.danger : UniColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.bottom, 14)
    }

    private func row(_ title: String, icon: ServiceMark, value: String? = nil) -> some View {
        let ink = icon == .remove ? UniColor.danger : UniColor.ink
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 6))
        return HStack(spacing: 13) {
            ServiceGlyph(icon, size: 22, ink: icon == .remove ? UniColor.danger : UniColor.inkSoft)
                .accessibilityHidden(true)
            layout {
                Text(title).uniFont(16, weight: .medium).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                if let value, !value.isEmpty {
                    Text(value).uniFont(14).monospacedDigit().foregroundStyle(UniColor.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(UniColor.tertiary.opacity(0.75)).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: 54).contentShape(Rectangle())
    }

    private var notificationLabel: String {
        if requestingPush { return "处理中" }
        switch notificationStatus {
        case .authorized: return "已开启"
        case .provisional: return "静默送达"
        case .ephemeral: return "临时允许"
        case .denied: return "已关闭"
        case .notDetermined: return "未设置"
        default: return ""
        }
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor
    private func changeNotifications() async {
        guard !requestingPush, auth.isAuthenticated else { return }
        requestingPush = true
        pushFailure = nil
        defer { requestingPush = false }
        if notificationStatus == .notDetermined {
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                await refreshNotificationStatus()
                if allowed && auth.isAuthenticated { UIApplication.shared.registerForRemoteNotifications() }
            } catch {
                pushFailure = "暂时无法申请通知权限，请稍后重试。"
            }
        } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            if !(await UIApplication.shared.open(url)) {
                pushFailure = "暂时无法打开通知设置，请在系统设置中查看。"
            }
        }
    }

    private var cacheLabel: String {
        if clearingCache { return "正在清理" }
        if cacheBytes == 0 { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file)
    }

    private func refreshCacheSize() {
        cacheBytes = ImagePipeline.shared.cachedDiskBytes
    }

    @MainActor private func clearCache() async {
        guard !clearingCache else { return }
        clearingCache = true
        didClear = false
        await ImagePipeline.shared.clearImageCache()
        refreshCacheSize()
        clearingCache = false
        didClear = true
    }
}

/// Three previews always show their own scheme, including while the host is switching.
private struct AppearanceSamples: View {
    @Binding var current: CampusAppearance
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 9))
        layout {
            ForEach(CampusAppearance.allCases) { mode in
                choice(mode, stacked: stacked)
            }
        }
        .sensoryFeedback(.selection, trigger: current)
    }

    private func choice(_ mode: CampusAppearance, stacked: Bool) -> some View {
        let picked = mode == current
        let layout = stacked ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 7))
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button {
            current = mode
        } label: {
            layout {
                ZStack {
                    sample(dark: mode == .dark)
                    if mode == .system {
                        sample(dark: true).mask {
                            HStack(spacing: 0) { Color.clear; Color.black }
                        }
                    }
                }
                .frame(maxWidth: stacked ? 68 : .infinity)
                .frame(height: stacked ? 46 : 62)
                .clipShape(shape)
                .overlay(shape.strokeBorder(picked ? UniColor.link : UniColor.mist, lineWidth: picked ? 2 : 1))
                .accessibilityHidden(true)
                HStack(spacing: 5) {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .uniFont(14, weight: .medium)
                        .accessibilityHidden(true)
                    Text(mode.title).uniFont(13, weight: picked ? .semibold : .medium)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: stacked ? .leading : .center)
            }
            .foregroundStyle(picked ? UniColor.link : UniColor.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : UniMotion.feedback, value: picked)
        }
        .buttonStyle(TactileButton(scale: 0.97))
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func sample(dark: Bool) -> some View {
        let ink = UniColor.inkSoft
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(UniColor.link.opacity(0.75)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(ink).frame(height: 3.5).padding(.trailing, 7)
                    Capsule().fill(ink.opacity(0.38)).frame(height: 2.5).padding(.trailing, 12)
                }
                Spacer(minLength: 1)
            }
            Capsule().fill(ink.opacity(0.40)).frame(height: 2.5).padding(.trailing, 10)
            Capsule().fill(ink.opacity(0.23)).frame(height: 2.5)
            Capsule().fill(UniColor.link.opacity(0.32)).frame(height: 4).padding(.horizontal, 7)
                .padding(.top, 1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UniColor.paper)
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

/// App 版本，设置页展示，也随意见反馈提交。
enum AppVersion {
    static var display: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }

    /// 设备型号与系统版本，如「iPhone15,2 · iOS 26.5」。
    static var device: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return "\(model) · iOS \(UIDevice.current.systemVersion)"
    }
}

private struct CampusAbout: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Image(scheme == .dark ? "BrandMarkOnDark" : "BrandMark")
                    .resizable().scaledToFit().frame(width: 104, height: 104)
                    .accessibilityHidden(true)
                Text("UniPO").uniFont(30, weight: .bold).padding(.top, 14)
                Text(AppVersion.display).uniFont(14, weight: .medium).monospacedDigit()
                    .foregroundStyle(UniColor.secondary).padding(.top, 6)
                Text("让校园里的好消息，每位同学都能看见。")
                    .uniFont(15).lineSpacing(4).foregroundStyle(UniColor.secondary)
                    .multilineTextAlignment(.center).padding(.top, 28)
                #if DEBUG && UNIPO_PERSONAL
                if TrialEnvironment.shared.offline {
                    UniNavigationLink { TrialPhotoCredits() } label: {
                        HStack(spacing: 12) {
                            ServiceGlyph(.photograph, size: 21)
                            Text("图片来源").uniFont(15, weight: .medium)
                            Spacer(minLength: 3)
                            Image(systemName: "chevron.right").uniFont(12, weight: .semibold)
                                .foregroundStyle(UniColor.tertiary)
                        }
                        .padding(.horizontal, 17).frame(minHeight: 56)
                        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton(scale: 0.987)).padding(.top, 42)
                }
                #endif
            }
            .foregroundStyle(UniColor.ink)
            .padding(.horizontal, 24).padding(.top, 62).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .background(UniColor.surface)
        .navigationTitle("关于").navigationBarTitleDisplayMode(.inline)
    }
}

struct BlockedUsersView: View {
    @Environment(AuthStore.self) private var auth
    @State private var users: [BlockedUser] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var busyUID: String?
    @State private var confirming: BlockedUser?

    var body: some View {
        UniDirectory(.management) {
            if isLoading && users.isEmpty {
                UniLoadingState("加载中…").listRowBackground(Color.clear)
            } else if let errorMessage, users.isEmpty {
                UniErrorState(errorMessage) { Task { await load() } }.listRowBackground(Color.clear)
            } else if users.isEmpty {
                UniEmptyState(icon: "hand.raised", title: "黑名单是空的",
                              message: "在对方主页的菜单里可以拉黑；拉黑后双方互相看不到内容，也不能私信")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(users) { user in
                        HStack(spacing: 12) {
                            UniAvatar(url: user.avatarUrl, name: user.nickname, size: 40, shape: .circle)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(user.nickname).uniFont(15, weight: .semibold).foregroundStyle(UniColor.ink)
                                if let blockedAt = user.blockedAt {
                                    Text("拉黑于 " + RelativeTime.text(from: blockedAt))
                                        .uniFont(11).foregroundStyle(UniColor.tertiary)
                                }
                            }
                            Spacer()
                            Button {
                                confirming = user
                            } label: {
                                Group {
                                    if busyUID == user.publicUid { UniBusy() } else { Text("解除") }
                                }
                                .uniFont(12, weight: .semibold)
                                .foregroundStyle(UniColor.ink)
                                .frame(minWidth: 60, minHeight: 32)
                                .background(UniColor.mist, in: Capsule())
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .disabled(busyUID != nil)
                        }
                    }
                } footer: {
                    Text("解除后不会自动恢复之前的关注关系。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(UniColor.paper)
        .navigationTitle("黑名单")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .uniConfirmationDialog("解除对 \(confirming?.nickname ?? "") 的拉黑？",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible) {
            Button("解除拉黑") { if let user = confirming { Task { await unblock(user) } } }
            Button("取消", role: .cancel) {}
        }
    }

    private func load() async {
        let owner = auth.profile?.id
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await APIClient.shared.blockedUsers()
            guard auth.profile?.id == owner else { return }
            users = result
        } catch {
            guard auth.profile?.id == owner else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }

    private func unblock(_ user: BlockedUser) async {
        busyUID = user.publicUid
        defer { busyUID = nil }
        do {
            let revision = auth.authenticationRevision
            let status = try await APIClient.shared.setBlocked(uid: user.publicUid, blocked: false)
            guard auth.authenticationRevision == revision else { return }
            users.removeAll { $0.publicUid == user.publicUid }
            CampusBlockChange(uid: user.publicUid, blocked: status.isBlockedEitherWay, revision: revision).notify()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "操作失败，请重试"
        }
    }
}

/// 我提交过的举报和处理结果（O03）。只展示结果，不展示处理人和其他人的举报。
struct MyReportsView: View {
    @Environment(AuthStore.self) private var auth
    @State private var reports: [MyReport] = []
    @State private var nextBeforeId: Int64?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        UniDirectory(.management) {
            if isLoading && reports.isEmpty {
                UniLoadingState("加载中…").listRowBackground(Color.clear)
            } else if let errorMessage, reports.isEmpty {
                UniErrorState(errorMessage) { Task { await load(reset: true) } }.listRowBackground(Color.clear)
            } else if reports.isEmpty {
                UniEmptyState(icon: "exclamationmark.bubble", title: "还没有举报记录",
                              message: "在帖子、评论的菜单或对方主页里可以举报，处理结果会出现在这里")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(reports) { report in
                        row(report)
                            .onAppear {
                                if report.id == reports.last?.id, nextBeforeId != nil { Task { await load(reset: false) } }
                            }
                    }
                } footer: {
                    Text("处理结果同时会发到「消息 → 通知」。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(UniColor.paper)
        .navigationTitle("我的举报")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(reset: true) }
        .task { await load(reset: true) }
    }

    private func row(_ report: MyReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("举报\(report.targetLabel) · \(report.categoryLabel)")
                    .uniFont(13, weight: .semibold)
                    .foregroundStyle(UniColor.ink)
                Spacer()
                Text(report.status == "PENDING" ? "待处理" : report.status == "IN_PROGRESS" ? "处理中" : "已结束")
                    .uniFont(11, weight: .semibold)
                    .foregroundStyle(report.isOpen ? UniColor.gold : UniColor.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((report.isOpen ? UniColor.gold : UniColor.mist).opacity(report.isOpen ? 0.12 : 0.6), in: Capsule())
            }
            if let excerpt = report.excerpt, !excerpt.isEmpty {
                Text(excerpt)
                    .uniFont(13)
                    .foregroundStyle(UniColor.inkSoft)
                    .lineLimit(2)
            }
            HStack {
                Text(report.result)
                    .uniFont(12, weight: .semibold)
                    .foregroundStyle(report.isOpen ? UniColor.secondary : UniColor.link)
                Spacer()
                Text(RelativeTime.text(from: report.handledAt ?? report.createdAt))
                    .uniFont(11)
                    .foregroundStyle(UniColor.tertiary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func load(reset: Bool) async {
        let owner = auth.profile?.id
        if reset { isLoading = true }
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await APIClient.shared.myReports(beforeId: reset ? nil : nextBeforeId)
            guard auth.profile?.id == owner else { return }
            reports = reset ? page.items : reports + page.items.filter { item in !reports.contains { $0.id == item.id } }
            nextBeforeId = page.nextBeforeId
        } catch {
            guard auth.profile?.id == owner else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }
}

/// 意见反馈：随附 App 版本和设备型号，不附账号以外的个人信息。
struct FeedbackView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var category: FeedbackCategory = .bug
    @State private var content = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var sent = false
    @State private var confirmDiscard = false

    private var trimmed: String { content.trimmingCharacters(in: .whitespacesAndNewlines) }
    // Jakarta @Size and Android measure strings in UTF-16 code units, including emoji.
    private var count: Int { trimmed.utf16.count }
    private var canSend: Bool { (5...1000).contains(count) && !isSending && !sent }

    var body: some View {
        UniDirectory(.management) {
            Section("类型") {
                UniChoiceBar("反馈类型", selection:$category, values:FeedbackCategory.allCases) { $0.title }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                TextField(placeholder, text: $content, axis: .vertical)
                    .lineLimit(6...12)
                    .focused($focused)
                VStack(alignment: .leading, spacing: 5) {
                    if count < 5 { Text("至少填写 5 个字符") }
                    if count > 1000 { Text("还需删减 \(count - 1000) 个字符").foregroundStyle(UniColor.danger) }
                    Text("\(count)/1000").monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.footnote).foregroundStyle(UniColor.secondary)
                .accessibilityElement(children: .combine)
            } header: {
                Text("描述")
            } footer: {
                Text("请勿填写密码、证件号码或其他隐私信息。会附上应用版本 \(AppVersion.display) 和设备型号，方便定位问题。")
            }
        }
        .font(.body)
        .disabled(isSending || sent)
        .scrollContentBackground(.hidden)
        .background(UniColor.paper)
        .navigationTitle("意见反馈")
        .navigationBarTitleDisplayMode(.inline)
        .uniBackProtected(!trimmed.isEmpty || isSending)
        .interactiveDismissDisabled(!trimmed.isEmpty || isSending)
        .toolbar {
            if !trimmed.isEmpty || isSending {
                UniTopItem(placement: .topBarLeading) {
                    Button("取消") { confirmDiscard = true }
                        .disabled(isSending || sent)
                        .uniConfirmationDialog("放弃这条反馈？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("放弃反馈", role: .destructive) { dismiss() }
                            Button("继续编辑", role: .cancel) {}
                        } message: {
                            Text("已填写的文字还没有提交。")
                        }
                }
            }
            UniTopItem(placement: .topBarTrailing) {
                if isSending { UniBusy().accessibilityLabel("正在提交反馈") } else {
                    Button("提交") { Task { await send() } }
                        .fontWeight(.semibold)
                        .disabled(!canSend)
                }
            }
        }
        .onAppear { focused = true }
        .uniAlert("已收到你的反馈", isPresented: $sent) {
            Button("好的") { dismiss() }
        } message: {
            Text("谢谢！我们会认真看每一条。")
        }
        .uniAlert("提交失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var placeholder: String {
        switch category {
        case .bug: return "哪里不好用？在哪个页面、做了什么操作（至少 5 个字）"
        case .suggestion: return "希望 UniPO 增加或改进什么"
        case .content: return "哪条内容有问题，或者你希望看到什么内容"
        case .other: return "想对我们说的话"
        }
    }

    private func send() async {
        guard canSend else { return }
        focused = false
        isSending = true
        defer { isSending = false }
        do {
            _ = try await APIClient.shared.submitFeedback(category: category, content: trimmed,
                                                          appVersion: AppVersion.display, device: AppVersion.device)
            sent = true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "请稍后重试"
        }
    }
}

/// 用户协议 / 隐私政策。正文由服务端提供，登录页和设置页共用。
struct LegalDocumentView: View {
    let kind: String
    let fallbackTitle: String

    @State private var document: LegalDocument?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if let document {
                VStack(alignment: .leading, spacing: 12) {
                    Text(document.version == document.effectiveDate
                         ? "\(document.effectiveDate) 起生效"
                         : "版本 \(document.version) · \(document.effectiveDate) 起生效")
                        .uniFont(12)
                        .foregroundStyle(UniColor.tertiary)
                    ForEach(Array(blocks(document.content).enumerated()), id: \.offset) { _, block in
                        blockView(block)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            } else if let errorMessage {
                UniErrorState(errorMessage) { Task { await load() } }
                    .padding(.top, 40)
            } else {
                UniLoadingState("加载中…").padding(.top, 40)
            }
        }
        .background(UniColor.paper)
        .navigationTitle(document?.title ?? fallbackTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private enum Block { case heading(String), bullet(String), paragraph(String) }

    /// 只识别「## 标题」「- 列表」和普通段落三种行，行内的 **加粗** 交给 AttributedString。
    private func blocks(_ text: String) -> [Block] {
        text.split(separator: "\n", omittingEmptySubsequences: true).map { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { return .heading(String(line.dropFirst(3))) }
            if line.hasPrefix("- ") { return .bullet(String(line.dropFirst(2))) }
            return .paragraph(line)
        }
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let text):
            Text(text)
                .uniFont(17, weight: .bold)
                .foregroundStyle(UniColor.ink)
                .padding(.top, 10)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(UniColor.tertiary)
                Text(inline(text)).foregroundStyle(UniColor.inkSoft)
            }
            .uniFont(14)
            .lineSpacing(4)
        case .paragraph(let text):
            Text(inline(text))
                .uniFont(14)
                .foregroundStyle(UniColor.inkSoft)
                .lineSpacing(4)
        }
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    private func load() async {
        errorMessage = nil
        do {
            document = try await APIClient.shared.legalDocument(kind: kind)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }
}
