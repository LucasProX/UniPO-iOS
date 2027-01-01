import SwiftUI
import UniPOCore
import UniPOUI

struct SocialPassportView: View {
    let initialReward: Int
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var badgeWidth: CGFloat = 70
    @State private var value: SocialPassport?
    @State private var issue: String?
    @State private var saving=false
    @State private var signing = false
    @State private var checkReceipt = 0
    @State private var reward=0
    @State private var opened: CheckPin?
    @State private var revision=0
    @State private var calendar=false
    @State private var display=false
    @State private var owner: TeamViewer?
    private var currentBook: SocialPassport? {
        guard owner == TeamViewer(auth), auth.isAuthenticated, value?.card.uid == auth.profile?.publicUid else { return nil }
        return value
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                if let issue {
                    Button { Task { await load() } } label: {
                        Label(issue, systemImage:"arrow.clockwise").font(.footnote)
                    }
                }
                if let value = currentBook {
                    PassportHeader(book:value,reward:reward)
                        .padding(.top, 8)
                    daily(value)
                    gallery(value)
                    settings(value)
                } else if issue == nil { UniBusy().frame(maxWidth:.infinity).padding(60) }
            }.padding(.horizontal,16).frame(maxWidth:680).frame(maxWidth:.infinity)
        }
        .background(UniColor.paper)
        .navigationTitle("我的名片").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.topBarTrailing) {
                Button("展示设置") { display=true }.disabled(currentBook == nil || saving)
                    .accessibilityIdentifier("passport.preferences")
            }
        }
        .fullScreenCover(isPresented:$calendar) {
            if let value = currentBook { CheckRecord(book:value) }
            else { unavailable { calendar = false } }
        }
        .fullScreenCover(item:$opened) { pin in
            if let value = currentBook, let current = value.pins.first(where: { $0.code == pin.code }) {
                NavigationStack {
                    PinMedallion(pin:current,book:value) { code in
                        opened=nil
                        guard let code else { return }
                        update(value) { $0.pin=code }
                    }
                }
            } else { unavailable { opened = nil } }
        }
        .uniNavigationDestination(isPresented: $display) {
            Group {
                if let value = currentBook { displayPreferences(value) }
                else {
                    UniFeedback("名片信息已变化", systemImage: "person.crop.circle.badge.exclamationmark",
                                description: Text("请返回名片，刷新后再查看。"))
                }
            }
            .navigationTitle("展示设置").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
        }
        .refreshable { await load() }
        .task(id:TeamViewer(auth)) {
            let viewer = TeamViewer(auth)
            if owner != viewer {
                reward = owner == nil ? initialReward : 0
                revision += 1
                owner=viewer
                signing = false
                checkReceipt = 0
                value=nil; issue=nil; calendar=false; display=false; opened=nil; saving=false
            }
            if !saving { await load() }
        }
        .onChange(of:phase) { _, new in if new == .active && !saving { Task { await load() } } }
        .sensoryFeedback(.success,trigger:reward) { a,b in b>0 && a != b }
    }

    private func unavailable(_ close: @escaping () -> Void) -> some View {
        NavigationStack {
            UniFeedback("名片信息已变化", systemImage:"person.crop.circle.badge.exclamationmark",
                                   description: Text("请返回名片，刷新后再查看。"))
                .toolbar { UniTopItem(placement:.cancellationAction) { UniBarButton(.close, action:close) } }
        }
    }

    private func daily(_ book: SocialPassport) -> some View {
        let large = typeSize >= .xxLarge
        let layout = large ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
                           : AnyLayout(HStackLayout(spacing:12))
        let gained = book.days.first { $0.date == book.today }?.xp ?? reward
        return VStack(spacing:10) {
            layout {
                HStack(spacing:10) {
                    CampusStreakFlame(streak:book.streak, best:book.bestStreak, logged:book.checkedInToday)
                    VStack(alignment:.leading,spacing:5) {
                        Text("连续签到 \(book.streak) 天")
                            .font(.headline).foregroundStyle(UniColor.ink).monospacedDigit()
                            .contentTransition(reduce ? .identity : .numericText())
                        Text("累计 \(book.totalDays) 天 · 最长 \(book.bestStreak) 天")
                            .font(.footnote).foregroundStyle(UniColor.secondary).monospacedDigit()
                        if gained > 0 && book.checkedInToday {
                            Text("今天 +\(gained) 经验").font(.footnote.weight(.semibold))
                                .foregroundStyle(UniColor.warmLabel).monospacedDigit()
                                .transition(reduce ? .identity : .opacity.combined(with:.offset(y:4)))
                        }
                    }
                    .animation(reduce ? nil : UniMotion.transition, value:book.checkedInToday)
                }
                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                Button {
                    if book.checkedInToday { calendar=true } else { Task { await check() } }
                } label: {
                    UniCommitLabel(book.checkedInToday ? "已签到" : "签到",
                                   systemImage: book.checkedInToday ? "checkmark" : "calendar",
                                   pending: signing, receipt: checkReceipt, stretch: large)
                }
                .buttonStyle(TactileButton(preserveBusyLabel: true))
                .accessibilityIdentifier("passport.daily")
                .disabled(saving)
                .accessibilityHint(book.checkedInToday ? "打开签到日历" : "记录今天的签到")
            }
            UniInsetRule()
            Button { calendar=true } label: {
                HStack(spacing:8) {
                    Text("签到日历").font(.subheadline.weight(.medium))
                    Spacer(minLength:0)
                    Text("仅自己可见").font(.footnote).foregroundStyle(UniColor.secondary)
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(UniColor.tertiary)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(TactileButton(scale:0.985))
            .accessibilityIdentifier("passport.calendar")
        }.padding(.horizontal,16).padding(.top,16).padding(.bottom,5).uniInsetCard(.sun, radius:21)
    }

    private func badgeChoice(_ book: SocialPassport, compact: Bool = false) -> some View {
        let pins = book.pins.filter(\.earned).map { ($0.code, $0.title) }
        let choices = [("AUTO", "自动佩戴")] + pins + [("NONE", "不佩戴")]
        let selected = Binding<String>(get:{ book.selectedPin }, set:{ code in
            if code != book.selectedPin { update(book) { $0.pin=code } }
        })
        return UniSelectionField("签到徽章", selection:selected, choices, compact:compact)
    }

    private func gallery(_ book: SocialPassport) -> some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                          : AnyLayout(HStackLayout(spacing:10))
        return VStack(alignment:.leading,spacing:12) {
            layout {
                HStack(spacing:6) {
                    Text("签到徽章").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("\(book.pins.filter(\.earned).count) / \(book.pins.count)")
                        .font(.footnote).foregroundStyle(UniColor.secondary).monospacedDigit()
                }.frame(maxWidth:.infinity,alignment:.leading)
                badgeChoice(book, compact:true)
                    .disabled(saving).accessibilityHint("选择佩戴方式")
            }
            if let goal=book.goalMessage {
                Text(goal).font(.footnote).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:min(175,badgeWidth)),spacing:5)],spacing:7) {
                ForEach(book.pins) { pin in badgeTile(pin,book:book) }
            }
        }.padding(.horizontal,13).padding(.top,8).padding(.bottom,13).uniGroupedSurface()
    }

    private func badgeTile(_ pin: CheckPin, book: SocialPassport) -> some View {
        let worn=book.currentPin == pin
        let status=worn ? "佩戴中" : pin.earned ? "已获得" : "尚未获得"
        return Button { opened=pin } label: {
            VStack(spacing:5) {
                Image(pin.art).resizable().scaledToFit().frame(width:55,height:55)
                    .saturation(pin.earned ? 1 : 0.12).opacity(pin.earned ? 1 : 0.42)
                    .overlay {
                        if !pin.earned {
                            Image(systemName:"lock.fill").font(.caption).foregroundStyle(UniColor.ink)
                                .frame(width:24,height:24).background(UniColor.surface.opacity(0.9),in:Circle())
                        }
                    }.overlay(alignment:.bottomTrailing) {
                        if worn {
                            Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(UniColor.actionInk,UniColor.actionFill)
                        }
                    }
                Text(pin.title).font(.subheadline.bold())
                    .foregroundStyle(worn ? UniColor.link : pin.earned ? UniColor.ink : UniColor.secondary)
                Text(pin.rule).font(.caption2).foregroundStyle(UniColor.secondary)
            }
            .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity).padding(.vertical,8)
            .background(worn ? UniColor.link.opacity(0.1) : Color.clear,in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.93)).disabled(saving)
        .accessibilityLabel(pin.title+"，"+pin.rule).accessibilityValue(status)
        .accessibilityIdentifier("passport.pin." + pin.code)
        .accessibilityAddTraits(worn ? .isSelected : [])
        .accessibilityHint("查看徽章和获得条件")
    }

    private func settings(_ book: SocialPassport) -> some View {
        VStack(alignment:.leading,spacing:13) {
            if let seal = book.card.seal(), let end = ActivityTime.parse(seal.expiresAt) {
                TimelineView(.explicit([Date(), end])) { time in
                    if let current = book.card.seal(on: time.date) {
                        Label(current.organization + " · " + current.roleLabel, systemImage: "checkmark.seal.fill")
                            .foregroundStyle(UniColor.link)
                    }
                }
            }
            UniNavigationLink { GovernanceView() } label: {
                HStack {
                    Label("校园身份申请与卸任",systemImage:"person.badge.shield.checkmark")
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption)
                }
            }
            Text("每天北京时间 0 点更新，连续签到每天多得 3 经验，额外奖励最多 60 经验。中断不影响已获得的徽章。")
                .font(.footnote).foregroundStyle(.secondary)
        }.font(.subheadline).padding(16).uniGroupedSurface().padding(.bottom,20)
    }

    private func displayPreferences(_ book: SocialPassport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 20) {
                    Text("同学看到的名片").uniFont(13, weight: .medium)
                        .foregroundStyle(UniColor.secondary)
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .center, spacing: 14) {
                        if let profile = auth.profile {
                            UniAvatar(url: profile.avatarUrl, name: profile.nickname, size: 58, shape: .circle)
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text(auth.profile?.nickname ?? "我").uniFont(19, weight: .semibold)
                                .foregroundStyle(UniColor.ink).fixedSize(horizontal: false, vertical: true)
                            StudentMarks(uid: book.card.uid, direct: book.card, level: true, expanded: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("passport.preview")
                }
                .padding(20)
                .background(LinearGradient(colors: [UniColor.link.opacity(0.09), UniColor.surface],
                                          startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .uniGroupedSurface()

                VStack(alignment: .leading, spacing: 0) {
                    Toggle("展示等级与经验", isOn: Binding(get: { book.showLevel }, set: { on in
                        update(book) { $0.showLevel = on }
                    }))
                    .toggleStyle(.switch).tint(UniColor.link)
                    .uniFont(15, weight: .medium).frame(minHeight: 56)
                    .accessibilityIdentifier("passport.level")
                    UniInsetRule()
                    badgeChoice(book).frame(minHeight: 56)
                    if !book.credentials.isEmpty {
                        let expiry = book.credentials.compactMap { ActivityTime.parse($0.identity.expiresAt) }
                        TimelineView(.explicit([Date()] + expiry.filter { $0 > Date() }.sorted())) { clock in
                            let active = book.credentials.filter { $0.identity.active(at: clock.date) }
                            if !active.isEmpty {
                                VStack(spacing: 0) {
                                    UniInsetRule()
                                    credentialChoice(book, active: active).frame(minHeight: 56)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16).uniGroupedSurface().disabled(saving)

                if saving { UniBusy("正在保存") }
                if let issue { Text(issue).uniFont(13).foregroundStyle(UniColor.danger) }
                HStack(alignment: .top, spacing: 8) {
                    ServiceGlyph(.lock, size: 16, ink: UniColor.tertiary)
                    Text("只显示已经核验且在任期内的组织身份。签到日期、连续天数和审核工作仅自己可见。")
                        .uniFont(13).lineSpacing(4).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 5)
            }
            .padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .background(UniColor.paper)
    }

    private func credentialChoice(_ book: SocialPassport, active: [SocialPassport.Choice]) -> some View {
        let selected = Binding<Int64>(get: {
            active.first(where: { $0.id == book.selectedGrant })?.id ?? 0
        }, set: { id in
            guard id == 0 || active.contains(where: { $0.id == id && $0.identity.active(at: Date()) }) else { return }
            update(book) { $0.grant = id == 0 ? nil : id }
        })
        let credentials = active.map { ($0.id, $0.identity.organization + " · " + $0.identity.roleLabel) }
        return UniSelectionField("校园认证", selection: selected, [(Int64(0), "不展示")] + credentials)
    }

    @MainActor private func load() async {
        guard owner == TeamViewer(auth), auth.isAuthenticated, let uid=auth.profile?.publicUid else {
            value=nil; issue="请先登录，再查看名片。"; return
        }
        revision+=1
        let stamp=revision
        do {
            let result=try await APIClient.shared.socialPassport()
            guard stamp==revision, owner == TeamViewer(auth), uid==auth.profile?.publicUid, !Task.isCancelled else { return }
            guard result.card.uid==uid else { throw URLError(.cannotParseResponse) }
            issue=nil
            withAnimation(reduce ? nil : UniMotion.transition) { value=result }
        } catch {
            if stamp==revision, !Task.isCancelled { issue=error.localizedDescription }
        }
    }
    @MainActor private func check() async {
        let viewer=TeamViewer(auth)
        guard !saving, viewer == owner, phase == .active, currentBook?.checkedInToday == false,
              let uid=auth.profile?.publicUid else { return }
        signing = true
        saving = true
        defer { if owner == viewer { saving = false; signing = false } }
        do {
            let result=try await APIClient.shared.dailyCheck()
            guard viewer == TeamViewer(auth), owner == viewer, uid==auth.profile?.publicUid else { return }
            guard uid == result.profile.publicUid, result.checkedInToday, result.profile.id == viewer.user else {
                throw URLError(.cannotParseResponse)
            }
            auth.applyProfile(result.profile)
            checkReceipt += 1
            reward=result.xpGained
            await load()
        } catch { if owner == viewer && viewer == TeamViewer(auth) { issue=error.localizedDescription } }
    }
    private func update(_ book:SocialPassport,_ edit:(inout SocialPassport.Display)->Void) {
        let viewer=TeamViewer(auth)
        guard !saving, viewer == owner, phase == .active, book.card.uid==auth.profile?.publicUid,
              currentBook?.version == book.version else { return }
        var choice=book.display
        edit(&choice)
        if let grant = choice.grant, !book.credentials.contains(where: {
            $0.id == grant && $0.identity.active(at: Date())
        }) {
            guard grant == book.selectedGrant else { return }
            choice.grant = nil
        }
        saving=true
        revision+=1
        Task { @MainActor in
            defer { if owner == viewer { saving=false } }
            guard viewer == TeamViewer(auth), owner == viewer else { return }
            do {
                let updated=try await APIClient.shared.saveDisplay(choice)
                guard viewer == TeamViewer(auth), owner == viewer else { return }
                guard updated.card.uid==auth.profile?.publicUid else { throw URLError(.cannotParseResponse) }
                issue=nil; revision+=1
                withAnimation(reduce ? nil : UniMotion.transition) { value=updated }
            } catch {
                guard viewer == TeamViewer(auth), owner == viewer else { return }
                await load()
                if owner == viewer && viewer == TeamViewer(auth) { issue=error.localizedDescription }
            }
        }
    }
}
