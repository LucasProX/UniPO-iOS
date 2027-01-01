import SwiftUI
import UniPOCore
import UniPOUI

enum PersonalArea: String, Identifiable {
    case journal, drafts, year, organize, posts, saved, help, history, positions, passport, contacts
    var id:String { rawValue }
}

extension View {
    func profileGroup() -> some View {
        background(Color(uiColor:.systemBackground), in:RoundedRectangle(cornerRadius:18,style:.continuous))
    }
}

struct ProfileGrowthCard: View {
    let user:UserProfile
    let value:AchievementView?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var progress:CGFloat {
        guard let value,value.totalTasks>0 else { return 0 }
        return min(1,max(0,CGFloat(value.completedTasks)/CGFloat(value.totalTasks)))
    }
    var body:some View {
        HStack(spacing:12) {
            ZStack {
                Circle().stroke(UniColor.mist,lineWidth:2.5)
                Circle().trim(from:0,to:progress).stroke(UniColor.link,style:StrokeStyle(lineWidth:2.5,lineCap:.round))
                    .rotationEffect(.degrees(-90)).animation(reduced ? nil : UniMotion.change,value:progress)
                ServiceGlyph(.growth, size: 19)
            }.frame(width:32,height:32)
            VStack(alignment:.leading,spacing:4) {
                Text("成长地图").font(.body.weight(.semibold))
                Group {
                    if let value {
                        Text("任务 \(value.completedTasks) / \(value.totalTasks)  ·  \(value.badges.filter(\.earned).count) 枚勋章")
                    } else { Text(user.major ?? "专业指南与学习计划") }
                }.font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength:2)
            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }.padding(.horizontal,16).padding(.vertical,12).contentShape(Rectangle())
    }
}

/// A pushed work page takes over verification until the system pops it.
/// Cancellation follows page visibility, including interactive back gestures.
struct ProfileAccessWatch: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let scope: String
    let refresh: Int
    let expiration: Date?
    let resume: @MainActor (Bool) -> Void
    let reload: @MainActor () async -> Void
    let expire: @MainActor (Date) -> Void

    func body(content:Content) -> some View {
        content
            .task(id:"\(scope):\(phase == .active):\(refresh)") {
                guard !Task.isCancelled else { return }
                resume(phase == .active)
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await reload()
                    do { try await Task.sleep(for:.seconds(45)) } catch { return }
                }
            }
            .task(id:expiration) {
                guard let end = expiration else { return }
                while end > Date() {
                    do { try await Task.sleep(for:.seconds(max(0.05,end.timeIntervalSinceNow))) }
                    catch { return }
                }
                guard !Task.isCancelled, phase == .active else { return }
                expire(end)
            }
    }
}

struct ProfileServices: View {
    let organizer: ActivityOrganizerProfile?
    let capabilities: Capabilities?
    let workload: DeskLoads
    let accessWatch: ProfileAccessWatch
    private var reload: @MainActor () async -> Void { accessWatch.reload }
    @State private var assignment: DeskLoads.Route?
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var activities: ActivityListTab?
    @State private var wordsAllowed = false

    private var school: Int64? { auth.profile?.schoolId }
    private var canPublish: Bool {
        guard let access = capabilities, school != nil, organizer?.canPublish == true else { return false }
        return access.has("activity.publish") || access.platformRole == "ADMIN"
    }
    private var teams: [StudentDuty] {
        (capabilities?.currentTeams ?? []).filter { $0.schoolId == school }
    }
    private var grants: [Capabilities.Assignment] {
        guard let access = capabilities, access.hasDesk else { return [] }
        return (access.grants ?? []).filter { $0.current(at:Date()) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                workspace
                if let access = capabilities, access.hasDesk {
                    if access.atSchool("letter.review",school) { mailbox }
                    if access.atSchool("student.verify",school) { verification }
                    if canPublish { agenda }
                    if access.canHandleReports || wordsAllowed { moderation(access) }
                }
                resources
            }
            .padding(.horizontal,16).padding(.top,12).padding(.bottom,32)
            .frame(maxWidth:680).frame(maxWidth:.infinity)
        }
        .background(UniColor.paper.ignoresSafeArea())
        .navigationTitle(capabilities?.hasDesk == true ? capabilities?.workTitle ?? "我的工作台" : "校园服务")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .fullScreenCover(item:$assignment,onDismiss:{ Task { await reload() } }) { action in
            DutyTarget(destination:action,organizer:organizer).environment(auth)
        }
        .uniNavigationDestination(item: $activities) { tab in
            ActivityListView(initialTab: tab.id, pushed: true).environment(auth)
                .toolbar(.visible, for: .navigationBar)
        }
        .onChange(of: activities) { before, after in
            if before != nil && after == nil { Task { await reload() } }
        }
        .task(id:"\(auth.authenticationRevision):\(school ?? 0):\(grants.map(\.id))") {
            wordsAllowed = false
            guard let page = CampusEditorSession(auth), grants.contains(where: {
                $0.scopeId == page.space.school && ["SCHOOL_OPERATOR","SCHOOL_AUTHORITY","STUDENT_UNION"].contains($0.role)
            }) else { return }
            let value = try? await APIClient.shared.schoolWordList(school:page.space.school,expectedRevision:page.revision)
            guard !Task.isCancelled, page.isActive(page,in:auth) else { return }
            wordsAllowed = value?.canEdit == true
        }
    }

    // The leader's team id is its grant id. Preserve other appointments, even with the same role.
    private var workspace: some View {
        let activeTeams = teams
        let activeGrants = grants
        let leaders = Set(activeTeams.filter(\.leader).map(\.id))
        return VStack(spacing:0) {
            ForEach(activeTeams) { duty in
                let scope = activeGrants.first { $0.id == duty.id && duty.leader }?.scopeName
                UniNavigationLink {
                    StudentOrganizationView(organization:duty.organization)
                } label: {
                    DeskIdentity(name:duty.name, position:duty.position, scope:scope,
                                 expiration:duty.expiresAt, opensTeam:true)
                }
                .buttonStyle(TactileButton(scale:0.984))
                .accessibilityLabel("\(duty.name)，\(duty.position)，任期至 \(termDate(duty.expiresAt))")
                .accessibilityHint("查看组织详情")
                .accessibilityIdentifier("duty.team.\(duty.id)")
                deskRule
            }
            ForEach(activeGrants.filter { !leaders.contains($0.id) }) { grant in
                DeskIdentity(name:grant.scopeName ?? grant.roleLabel,
                             position:grant.scopeName == nil ? nil : grant.roleLabel,
                             scope:nil, expiration:grant.expiresAt, opensTeam:false)
                deskRule
            }
            if capabilities?.platformRole == "ADMIN" && activeGrants.isEmpty && activeTeams.isEmpty {
                DeskIdentity(name:"平台管理员",position:nil,scope:nil,expiration:nil,opensTeam:false)
                deskRule
            }
            if !activeTeams.isEmpty || !activeGrants.isEmpty {
                Button {
                    DutyLetterRequest(viewer: TeamViewer(auth), review: true).post()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "envelope.open").foregroundStyle(UniColor.gold)
                        Text("重读任职信").font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.weight(.medium))
                            .foregroundStyle(UniColor.tertiary)
                    }
                    .frame(minHeight: 46).padding(.horizontal, 16).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton())
                .accessibilityIdentifier("duty.letter.read")
                deskRule
            }
            shortcuts
        }.deskSurface()
    }

    private var shortcuts: some View {
        let invites = capabilities?.positionInvites ?? 0
        let bulletins = capabilities?.atSchool("post.validity",school) == true
        let count = 2 + (canPublish ? 2 : 0) + (bulletins ? 1 : 0)
        let columns = typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : count > 4 ? 3 : count
        return LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:columns),spacing:12) {
            if canPublish {
                Button { assignment = .publish } label: {
                    DeskShortcut("发布活动",.create)
                }.accessibilityIdentifier("duty.publish")
                Button { activities = ActivityListTab(id:"organized") } label: {
                    DeskShortcut("活动管理",.date)
                }.accessibilityLabel("管理我发布的活动")
                    .accessibilityIdentifier("duty.organized")
            }
            UniNavigationLink { StudentTeamsView(changed:reload) } label: {
                DeskShortcut(invites > 0 ? "任职邀请" : "组织任职",.people,count:invites)
            }
            .accessibilityLabel(invites > 0 ? "任职邀请，\(invites) 份待确认" : "本校组织与任职")
            .accessibilityIdentifier("duty.appointments")
            if bulletins {
                UniNavigationLink { CampusGate { SchoolBulletinsView() } } label: {
                    DeskShortcut("本校通知",.notice)
                }.accessibilityIdentifier("duty.bulletins")
            }
            Button { activities = ActivityListTab(id:"history") } label: {
                DeskShortcut("参与记录",.history)
            }.accessibilityLabel("我参加过的")
                .accessibilityIdentifier("duty.history")
        }
        .buttonStyle(TactileButton(scale:0.97))
        .padding(.vertical,15)
    }

    private var agenda: some View {
        let vertical = typeSize.isAccessibilitySize
        let layout = vertical ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                              : AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:10))
        return VStack(alignment:.leading,spacing:10) {
            layout {
                Text("近期活动").font(.headline).foregroundStyle(UniColor.ink)
                    .accessibilityAddTraits(.isHeader)
                if !vertical { Spacer(minLength:0) }
                if let events = workload.events {
                    Text("30 天内 \(events.upcoming) 场").font(.footnote).foregroundStyle(UniColor.tertiary)
                        .monospacedDigit().contentTransition(still ? .identity : .numericText())
                }
            }.padding(.horizontal,4)
            if let events = workload.events {
                if events.items.isEmpty {
                    Button { activities = ActivityListTab(id:"organized") } label: {
                        DeskResource(events.upcoming == 0 ? "近期暂无活动" : "查看我发布的活动",.date)
                    }.buttonStyle(TactileButton()).deskSurface()
                } else {
                    ForEach(events.items) { item in
                        Button { assignment = .event(item) } label: {
                            OrganizerRow(task:item).deskSurface().contentShape(Rectangle())
                        }
                        .buttonStyle(TactileButton(scale:0.985))
                        .accessibilityIdentifier("duty.event.\(item.id)")
                    }
                    if events.upcoming > events.items.count {
                        Button { activities = ActivityListTab(id:"organized") } label: {
                            DeskResource("全部 \(events.upcoming) 场 · 共 \(events.pending) 人待审",.timetable)
                        }.buttonStyle(TactileButton()).deskSurface()
                    }
                }
            } else {
                Button { Task { await reload() } } label: {
                    DeskResource("重新获取活动安排",.history)
                }.buttonStyle(TactileButton()).deskSurface()
            }
        }
    }

    private var mailbox: some View {
        UniNavigationLink {
            LetterDeskView(start:workload.letters?.tray ?? .waiting).modifier(accessWatch)
        } label: {
            VStack(alignment:.leading,spacing:12) {
                HStack(spacing:10) {
                    ServiceGlyph(.mail, size: 22)
                    Text("表白墙审核").font(.headline).foregroundStyle(UniColor.ink)
                    Spacer(minLength:2)
                    Text(workload.letters?.callToAction ?? "进入信箱")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.link)
                }
                if let mail = workload.letters {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
                    layout {
                        DeskNumber("待领取",mail.waiting,highlight:true)
                        DeskNumber("在审",mail.held,highlight:true)
                        DeskNumber("已处理",mail.handled)
                    }
                    if mail.held > 0, let raw = mail.firstDeadline, ActivityTime.parse(raw) != nil {
                        Text("最早截止于 \(ActivityTime.short(raw))").font(.footnote).foregroundStyle(UniColor.link)
                    }
                }
            }.padding(.vertical,16).contentShape(Rectangle())
        }.buttonStyle(TactileButton(scale:0.985)).deskSurface()
    }

    private var verification: some View {
        let ids = workload.identities
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:14)) : AnyLayout(HStackLayout())
        return VStack(alignment:.leading,spacing:12) {
            deskHeading("组织与授权")
            layout {
                verificationLink("身份核验","pending","待核验身份",ids?.pending)
                verificationLink("在任授权","active","在任授权",ids?.active)
                verificationLink("任期交接","expiring","任期交接",ids?.expiring)
            }.padding(.vertical,16).deskSurface()
        }
    }

    private func verificationLink(_ title:String,_ mode:String,_ detail:String,_ count:Int?) -> some View {
        UniNavigationLink {
            IdentityQueue(mode:mode,title:detail).modifier(accessWatch)
        } label: {
            DeskNumber(title,count,highlight:mode != "active",opens:true)
        }.buttonStyle(TactileButton())
    }

    private func moderation(_ access: Capabilities) -> some View {
        VStack(alignment:.leading,spacing:11) {
            deskHeading("内容管理")
            VStack(spacing:0) {
                if access.canHandleReports {
                    UniNavigationLink { ModerationQueueView() } label: { DeskResource("内容审核",.shield) }
                        .accessibilityIdentifier("report.queue.open")
                }
                if access.canReviewCommunity(school:school) {
                    deskRule
                    UniNavigationLink { CampusGate { CommunityReviews() } } label: {
                        DeskResource("闲置与圈子审核",.circles)
                    }
                }
                if wordsAllowed {
                    if access.canHandleReports || access.canReviewCommunity(school:school) { deskRule }
                    UniNavigationLink { SchoolWordListView() } label: { DeskResource("本校词库",.resume) }
                        .accessibilityIdentifier("school.words.open")
                }
            }.buttonStyle(TactileButton(scale:0.985)).deskSurface()
        }
    }

    private var resources: some View {
        VStack(alignment:.leading,spacing:11) {
            deskHeading("校园事务")
            VStack(spacing:0) {
                UniNavigationLink { GovernanceView() } label: { DeskResource("组织申请与授权",.people) }
                deskRule
                UniNavigationLink { MyReportsView() } label: { DeskResource("举报与申诉",.shield) }
                deskRule
                UniNavigationLink { CampusHubView() } label: { DeskResource("校园共建",.school) }
                deskRule
                UniNavigationLink { PilotJournalView() } label: { DeskResource("试点记录与数据授权",.resume) }
            }.buttonStyle(TactileButton(scale:0.985)).deskSurface()
        }
    }

    private func deskHeading(_ title:String) -> some View {
        Text(title).font(.headline).foregroundStyle(UniColor.ink)
            .padding(.horizontal,4).accessibilityAddTraits(.isHeader)
    }
    private var deskRule: some View {
        Rectangle().fill(UniColor.mist).frame(height:0.7)
    }
}

private extension View {
    func deskSurface() -> some View {
        padding(.horizontal,15)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(UniColor.surface,in:RoundedRectangle(cornerRadius:UniRadius.tile,style:.continuous))
    }
}

private struct DeskIdentity: View {
    let name: String
    let position: String?
    let scope: String?
    let expiration: String?
    let opensTeam: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing:12) {
            if !typeSize.isAccessibilitySize {
                ServiceGlyph(.school,size:25).frame(width:44,height:44)
                    .background(UniColor.link.opacity(0.08),in:RoundedRectangle(cornerRadius:13,style:.continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:5) {
                if let scope, !scope.isEmpty, scope != name {
                    Text(scope).font(.caption.weight(.medium)).foregroundStyle(UniColor.tertiary)
                }
                Text(name).font(.title3.bold()).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal:false,vertical:true)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:10) { identityDetails }.fixedSize(horizontal:true,vertical:false)
                    VStack(alignment:.leading,spacing:4) { identityDetails }
                }
            }
            .multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
            if opensTeam {
                Image(systemName:"chevron.right").font(.footnote.bold())
                    .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
            }
        }
        .padding(.vertical,17).contentShape(Rectangle())
    }

    @ViewBuilder private var identityDetails: some View {
        if let position, position != name {
            Text(position).font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
        }
        if let date = ActivityTime.parse(expiration) {
            let parts = ActivityTime.calendar.dateComponents([.year,.month,.day],from:date)
            if let y = parts.year, let m = parts.month, let d = parts.day {
                Text("任期至 \(String(y)).\(m).\(d)").font(.caption).monospacedDigit()
                    .foregroundStyle(UniColor.secondary).accessibilityLabel("任期至 \(termDate(expiration))")
            }
        }
    }

}

private struct DeskShortcut: View {
    let title: String
    let mark: ServiceMark
    let count: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, _ mark: ServiceMark, count: Int = 0) {
        self.title = title
        self.mark = mark
        self.count = count
    }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(HStackLayout(spacing:12)) : AnyLayout(VStackLayout(spacing:7))
        layout {
            ServiceGlyph(mark, size: 22)
                .overlay(alignment: .topTrailing) {
                    if count > 0 && !large {
                        Text("\(count)").uniFont(10, weight: .bold).foregroundStyle(UniColor.actionInk)
                            .monospacedDigit().padding(.horizontal,4).frame(minWidth:16,minHeight:16)
                            .background(UniColor.actionFill,in:Capsule())
                            .offset(x: 9, y: -7)
                    }
                }
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                .multilineTextAlignment(large ? .leading : .center)
                .fixedSize(horizontal:false,vertical:true)
            if large && count > 0 { Text("\(count)").foregroundStyle(UniColor.link) }
        }
        .frame(maxWidth:.infinity,minHeight:44,alignment:large ? .leading : .center)
        .contentShape(Rectangle())
    }
}

private struct DeskNumber: View {
    let title: String
    let value: Int?
    let highlight: Bool
    let opens: Bool
    init(_ title:String,_ value:Int?,highlight:Bool = false,opens:Bool = false) {
        self.title = title
        self.value = value
        self.highlight = highlight
        self.opens = opens
    }

    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:4) {
                Text(title).font(.footnote).foregroundStyle(UniColor.secondary)
                if opens { Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(UniColor.tertiary) }
            }
            if let value {
                Text("\(value)").font(.title2.bold()).monospacedDigit().contentTransition(.numericText())
                    .foregroundStyle(highlight && value > 0 ? UniColor.link : UniColor.ink)
            } else {
                Text("查看").font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
            }
        }
        .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
        .accessibilityElement(children:.combine)
    }
}

private struct DeskResource: View {
    let title: String
    let mark: ServiceMark
    init(_ title: String, _ mark: ServiceMark) {
        self.title = title
        self.mark = mark
    }
    var body: some View {
        HStack(spacing:13) {
            ServiceGlyph(mark, size: 21)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                .multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"chevron.right").font(.caption.bold())
                .foregroundStyle(UniColor.tertiary.opacity(0.72)).accessibilityHidden(true)
        }
        .padding(.vertical,15).contentShape(Rectangle())
    }
}
