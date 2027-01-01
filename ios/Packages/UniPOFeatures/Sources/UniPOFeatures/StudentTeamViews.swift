import SwiftUI
import UniPOCore
import UniPOUI

func termDate(_ raw: String?) -> String {
    guard let date = ActivityTime.parse(raw) else { return "" }
    let format = DateFormatter()
    format.timeZone = ActivityTime.zone
    format.locale = Locale(identifier:"zh_CN")
    format.dateFormat = "yyyy.M.d HH:mm"
    return format.string(from: date)
}

private struct TeamWatch: Equatable {
    let viewer: TeamViewer
    let phase: ScenePhase
    let tab: Int
    var team: Int64? = nil
}

private struct TeamObserver: Equatable {
    let watch: TeamWatch
    let form: String?
}

/// Leave the editor and its @State mounted while the system covers the scene.
/// A failed permission refresh must not expose or silently discard an unfinished form.
private struct TeamPrivacy: ViewModifier {
    let authorized: Bool
    let failure: String?
    var close: (() -> Void)? = nil
    var confirmDiscard = false
    let retry: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    @State private var confirming = false

    @ViewBuilder private var status: some View {
        if !auth.isAuthenticated {
            UniFeedback("登录已失效",systemImage:"person.crop.circle.badge.exclamationmark",
                                   description:Text("请重新登录后查看学生组织。"))
        } else if let failure {
            UniErrorState(failure,retry:retry)
        } else {
            UniBusy("正在核对任职信息")
        }
    }

    func body(content: Content) -> some View {
        content
            .disabled(!authorized)
            .allowsHitTesting(authorized)
            .accessibilityHidden(!authorized)
            .opacity(authorized ? 1 : 0)
            .overlay {
                if !authorized {
                    ZStack {
                        Color(uiColor:.systemBackground).ignoresSafeArea()
                        if phase == .active {
                            if let close {
                                NavigationStack {
                                    status
                                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                                        .navigationTitle("学生组织")
                                        .navigationBarTitleDisplayMode(.inline)
                                        .toolbar {
                                            UniTopItem(placement:.cancellationAction) {
                                                UniBarButton(.close) {
                                                    if confirmDiscard { confirming = true }
                                                    else { close() }
                                                }.accessibilityIdentifier("team.verification.close")
                                            }
                                        }
                                        .uniConfirmationDialog("未保存的修改可能丢失，仍要关闭吗？",
                                                            isPresented:$confirming,titleVisibility:.visible) {
                                            Button("关闭页面",role:.destructive,action:close)
                                            Button("留在此页",role:.cancel) {}
                                        }
                                }
                            } else { status }
                        }
                    }
                }
            }
            .onChange(of:authorized) { _, ready in if ready { confirming = false } }
    }
}

/// Renew exactly the pages the student has opened. A revoked seat on an older page
/// must not survive a foreground refresh or an invitation change.
private func appointments(team: Int64?, cursor: String?, visible: Int) async throws -> ([TeamAppointment], String?) {
    var rows: [TeamAppointment] = []
    var next = cursor
    var seen = Set<Int64>()
    for _ in 0..<max(1,(visible + 19) / 20) {
        try Task.checkCancellation()
        let page = try await APIClient.shared.teamAppointments(team:team,cursor:next)
        rows += page.items.filter { (team == nil || $0.teamId == team) && $0.currentTerm && seen.insert($0.id).inserted }
        next = page.hasMore ? page.nextCursor : nil
        if next == nil { break }
    }
    return (rows,next)
}

private func waitForExpiry(_ deadline: Date?) async -> Bool {
    guard let deadline else { return false }
    do {
        while deadline > Date() {
            try await Task.sleep(for:.seconds(max(0.05,deadline.timeIntervalSinceNow)))
        }
        return !Task.isCancelled
    } catch { return false }
}

/// Only a public organization id travels through navigation. A current duty is resolved for every visit.
struct OrganizationLink: View {
    let organization: StudentOrganization
    var position: String? = nil
    private var emblem: ServiceMark {
        switch organization.role {
        case "STUDENT_UNION": return .school
        case "COLLEGE_UNION": return .people
        case "MAJOR_REP": return .book
        default: return .circles
        }
    }
    var body: some View {
        UniNavigationLink { StudentOrganizationView(organization: organization) } label: {
            HStack(spacing:12) {
                ServiceGlyph(emblem,size:22).frame(width:42,height:42)
                    .background(UniColor.paper,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    Text(organization.name).font(.headline)
                    Text(position ?? [organization.kind,organization.scope].compactMap { $0 }.joined(separator:" · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let end = organization.expiresAt {
                        Text("任期至 \(termDate(end))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical,4)
        }.accessibilityIdentifier("team.link.\(organization.id)")
    }
}

struct StudentTeamsView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var mine = true
    @State private var assignments: [TeamAppointment] = []
    @State private var organizations: [StudentOrganization] = []
    @State private var duties: [StudentDuty] = []
    @State private var cursor: String?
    @State private var loading = false
    @State private var problem: String?
    @State private var generation = 0
    @State private var verified: TeamWatch?
    @State private var owner: TeamViewer?
    @State private var expiration: Date?
    var changed: @MainActor () async -> Void
    private var watcher: TeamWatch { TeamWatch(viewer:TeamViewer(auth),phase:phase,tab:mine ? 0 : 1) }
    private var visible: Bool { phase == .active && auth.isAuthenticated && watcher == verified }

    var body: some View {
        UniDirectory(.management) {
            UniChoiceBar("学生组织",selection:$mine, [(true,"我的任职"),(false,"本校组织")]).listRowBackground(Color.clear)
            Group {
                if let problem {
                    Section {
                        Text(problem).foregroundStyle(.secondary)
                        Button("重新加载") { Task { await load() } }
                    }
                } else if mine {
                    if !duties.isEmpty {
                        Section("我的组织") {
                            ForEach(duties) { duty in
                                OrganizationLink(organization:duty.organization, position:duty.position)
                            }
                        }
                    }
                    if !assignments.isEmpty {
                        Section("邀请与任期") {
                            ForEach(assignments) { seat in
                                AppointmentCard(seat:seat,manager:false) {
                                    await load()
                                    await changed()
                                }
                            }
                        }
                    } else if !loading && duties.isEmpty {
                        UniFeedback {
                            Label { Text("暂无任职邀请") } icon: { ServiceGlyph(.mail, size: 20) }
                        } description: {
                            Text("负责人可用你的公开 ID 邀请你。确认接任后，「我的」会出现工作台。")
                        } actions: {
                            Button("浏览本校组织") { mine = false }
                        }
                    }
                } else {
                    Section {
                        ForEach(organizations) { organization in
                            OrganizationLink(organization:organization)
                        }
                        if organizations.isEmpty && !loading {
                            Text("本校还没有通过核验的学生组织").foregroundStyle(.secondary)
                        }
                    } header: { Text("经核验的学生组织") }
                      footer: { Text("按负责人任期管理。同名组织的成员、职位和活动各自独立。") }
                }
                if loading { UniBusy().frame(maxWidth:.infinity) }
                else if cursor != nil { Button("加载更多") { Task { await load(more:true) } } }
            }
        }
        .navigationTitle("学生组织").navigationBarTitleDisplayMode(.inline)
        .toolbar { UniTopItem(placement:.topBarTrailing) { UniNavigationLink("申请身份") { GovernanceView() } } }
        .refreshable { await load() }
        .modifier(TeamPrivacy(authorized:visible,failure:problem) { Task { await load() } })
        .task(id:watcher) {
            guard !Task.isCancelled else { return }
            verified = nil
            generation += 1
            loading = false
            if phase == .background || owner != watcher.viewer { reset() }
            owner = watcher.viewer
            guard phase == .active else { return }
            if mine { organizations = [] }
            else { duties = []; assignments = [] }
            await load()
            while mine && !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(40)) } catch { return }
                if !loading { await load() }
            }
        }
        .task(id:expiration) {
            guard await waitForExpiry(expiration), visible else { return }
            // Updating the task's deadline before the await would cancel its own refresh.
            discardExpired(schedule:false)
            if mine { await changed() }
            if !Task.isCancelled { await load() }
        }
    }

    @MainActor private func reset() {
        generation += 1
        duties = []; assignments = []; organizations = []
        cursor = nil; problem = nil; loading = false; expiration = nil
    }

    private func discardExpired(schedule: Bool = true) {
        duties.removeAll { !$0.active() }
        assignments.removeAll { !$0.currentTerm }
        organizations.removeAll { (ActivityTime.parse($0.expiresAt) ?? .distantPast) <= Date() }
        guard schedule else { return }
        expiration = (duties.map(\.expiresAt) + assignments.map(\.expiresAt) +
                      organizations.compactMap(\.expiresAt)).compactMap { ActivityTime.parse($0) }.min()
    }

    @MainActor private func load(more: Bool = false) async {
        guard phase == .active, auth.isAuthenticated, !more || (visible && !loading && cursor != nil) else { return }
        generation += 1
        let key = generation, next = more ? cursor : nil, request = watcher
        func current() -> Bool { key == generation && request == watcher && !Task.isCancelled }
        loading = true
        problem = nil
        defer { if key == generation { loading = false } }
        do {
            let api = APIClient.shared
            if mine {
                let count = more ? 0 : assignments.count
                async let rights = api.capabilities()
                async let offers = appointments(team:nil,cursor:next,visible:count)
                let (access,result) = try await (rights, offers)
                guard current() else { return }
                duties = access.currentTeams.filter { $0.schoolId == request.viewer.school }
                let known = Set(assignments.map(\.id))
                assignments = more ? assignments + result.0.filter { !known.contains($0.id) } : result.0
                cursor = result.1
            } else {
                let result = try await api.studentOrganizations(cursor:next)
                guard current() else { return }
                let known = Set(organizations.map(\.id))
                organizations = more ? organizations + result.items.filter { !known.contains($0.id) } : result.items
                cursor = result.hasMore ? result.nextCursor : nil
            }
            discardExpired()
            verified = request
        } catch {
            guard current() else { return }
            reset()
            problem = error.localizedDescription
            verified = request
        }
    }
}

struct StudentOrganizationView: View {
    let organization: StudentOrganization
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @State private var duty: StudentDuty?
    @State private var tab = 0
    @State private var events: [ActivityView] = []
    @State private var positions: [TeamPosition] = []
    @State private var members: [TeamAppointment] = []
    @State private var generation = 0
    @State private var cursor: String?
    @State private var loading = false
    @State private var problem: String?
    @State private var sheet: TeamForm?
    @State private var archive: TeamPosition?
    @State private var archiving = false
    @State private var verified: TeamWatch?
    @State private var owner: TeamViewer?
    @State private var expiration: Date?
    private var leader: Bool { duty?.leader == true && duty?.active() == true }
    private var canPublish: Bool { duty?.allows(.publish) == true && phase == .active }
    private var watcher: TeamWatch {
        TeamWatch(viewer:TeamViewer(auth),phase:phase,tab:tab,team:organization.id)
    }
    private var visible: Bool { phase == .active && auth.isAuthenticated && watcher == verified }
    private var observer: TeamObserver { TeamObserver(watch:watcher,form:sheet?.id) }
    private var privacy: TeamPrivacy {
        TeamPrivacy(authorized:visible,failure:problem) { Task { await load() } }
    }

    private var organizationHeader: some View {
        VStack(alignment:.leading,spacing:11) {
            Text(organization.name).font(.title2.bold()).foregroundStyle(UniColor.ink)
                .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("team.detail.name")
            if let duty, duty.active() {
                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:6))
                                              : AnyLayout(HStackLayout(spacing:10))
                layout {
                    Text(duty.position).font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
                        .padding(.horizontal,9).padding(.vertical,5)
                        .background(UniColor.link.opacity(0.1),in:RoundedRectangle(cornerRadius:8,style:.continuous))
                    Text("任期至 \(termDate(duty.expiresAt))").font(.caption).monospacedDigit()
                        .foregroundStyle(UniColor.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Text(duty.leader ? "管理活动、设置职位和邀请成员" : StudentPower.describe(duty.powers))
                    .font(.subheadline).foregroundStyle(UniColor.inkSoft).lineSpacing(4)
                    .fixedSize(horizontal:false,vertical:true)
            } else {
                Text([organization.kind,organization.scope].compactMap { $0 }.joined(separator:" · "))
                    .font(.subheadline).foregroundStyle(UniColor.secondary)
            }
        }.padding(.vertical,7)
    }

    var body: some View {
        UniDirectory(.management) {
            Group {
                Section {
                    organizationHeader
                    if canPublish && tab == 0 {
                        Button { sheet = .publish } label: {
                            Label { Text("发布活动").font(.subheadline.weight(.semibold)) }
                                  icon: { ServiceGlyph(.create,size:20) }
                                .frame(maxWidth:.infinity,minHeight:44)
                                .background(UniColor.link.opacity(0.08),in:RoundedRectangle(cornerRadius:12,style:.continuous))
                        }
                        .buttonStyle(TactileButton(scale:0.985)).foregroundStyle(UniColor.link)
                        .accessibilityIdentifier("team.detail.publish")
                    }
                }
                if leader {
                    UniChoiceBar("组织管理",selection:$tab, [(0,"组织活动"),(1,"职位"),(2,"成员")]).listRowBackground(Color.clear)
                }
                if let problem {
                    Text(problem).foregroundStyle(.secondary)
                    Button("重新加载") { Task { await load() } }
                } else if leader && tab == 1 {
                    positionList
                } else if leader && tab == 2 {
                    memberList
                } else {
                    eventList
                }
                if loading { UniBusy().frame(maxWidth:.infinity) }
                else if cursor != nil { Button("加载更多") { Task { await load(more:true) } } }
            }
        }
        .navigationTitle(organization.kind).navigationBarTitleDisplayMode(.inline)
        .disabled(archiving)
        .refreshable { await load() }
        .modifier(privacy)
        .task(id:observer) {
            guard sheet == nil else { return }
            await monitor(formID:nil)
        }
        .task(id:sheet == nil ? expiration : nil) {
            guard sheet == nil, await waitForExpiry(expiration), visible, sheet == nil else { return }
            members.removeAll { !$0.currentTerm }
            if duty?.active() == false { expireDuty() }
            await load()
        }
        .fullScreenCover(item:$sheet) { form in formPage(form) }
        .uniAlert("归档空缺职位？", isPresented:Binding(get:{archive != nil},set:{ if !$0 { archive = nil } }),presenting:archive) { job in
            Button("归档",role:.destructive) { Task { await archivePosition(job) } }
            Button("取消",role:.cancel) {}
        } message: { job in Text("归档后不再显示「\(job.title)」。") }
    }

    // A full-screen cover can cancel the presenting list's tasks. Attach the
    // checks to the visible surface and keep each form mounted during retries.
    private func formPage(_ form: TeamForm) -> some View {
        ZStack {
            Color(uiColor:.systemBackground).ignoresSafeArea()
            if let duty {
                switch form {
                case .publish: TeamPublication(duty:duty) { await revalidateForm() }
                case .findEvents: ActivityListView(team:organization.id)
                case .invite(let job): InviteStudent(duty:duty,position:job) { await revalidateForm() }
                case .position(let previous): PositionEditor(duty:duty,position:previous) { await revalidateForm() }
                }
            }
        }
        .environment(auth)
        .modifier(TeamPrivacy(authorized:visible && form.permitted(by:duty),failure:problem,
                              close:{ sheet = nil },confirmDiscard:form.editsContent) {
            Task { await load() }
        })
        .task(id:watcher) { await monitor(formID:form.id) }
        .task(id:duty?.expiresAt) {
            guard await waitForExpiry(ActivityTime.parse(duty?.expiresAt)), sheet?.id == form.id,
                  duty?.active() != true else { return }
            expireDuty()
        }
    }

    @MainActor private func expireDuty() {
        duty = nil
        sheet = nil
        archive = nil
        verified = nil
        events = []; members = []; positions = []
    }

    @MainActor private func monitor(formID: String?) async {
        let snapshot = watcher
        guard !Task.isCancelled, sheet?.id == formID else { return }
        verified = nil
        generation += 1
        loading = false
        archive = nil
        if owner != snapshot.viewer || !auth.isAuthenticated {
            clearPages()
            duty = nil
            sheet = nil
            owner = snapshot.viewer
            if tab != 0 { tab = 0; return }
            if formID != nil || !auth.isAuthenticated { return }
        }
        if phase == .background { clearPages() }
        guard phase == .active else { return }
        if let sheet, !sheet.permitted(by:duty) { expireDuty(); return }
        await load()
        while !Task.isCancelled, snapshot == watcher, sheet?.id == formID {
            do { try await Task.sleep(for:.seconds(40)) } catch { return }
            guard !Task.isCancelled, snapshot == watcher, sheet?.id == formID else { return }
            if !loading && !archiving && (duty != nil || sheet != nil) { await load(review:true) }
        }
    }

    private var positionList: some View {
        Section {
            Button { sheet = .position(nil) } label: { Label { Text("新建职位") } icon: { ServiceGlyph(.create, size: 20) } }
            if positions.isEmpty && !loading {
                Text("还没有设置职位。先新建职位并选择工作权限，再邀请同学。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(positions) { job in
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text(job.title).font(.headline)
                        Spacer()
                        UniMenu {
                            UniMenuOption("编辑职位",systemImage:"pencil") { sheet = .position(job) }
                            if job.vacant {
                                UniMenuOption("归档",systemImage:"archivebox",role:.destructive) { archive = job }
                            }
                        } label: {
                            UniBarGlyph(.more, size: 20).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                        }.accessibilityLabel("管理\(job.title)")
                    }
                    Text(StudentPower.describe(job.powers)).font(.subheadline).foregroundStyle(UniColor.secondary)
                        .lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8))
                                                          : AnyLayout(HStackLayout(spacing:12))
                    layout {
                        Text("\(job.members) 在任 · \(job.invited) 待接任").font(.footnote)
                            .monospacedDigit().foregroundStyle(UniColor.inkSoft)
                        if !size.isAccessibilitySize { Spacer(minLength:0) }
                        Button("邀请") { sheet = .invite(job) }.buttonStyle(UniAction())
                    }
                }.padding(.vertical,5)
            }
        } footer: {
            Text("每个职位可组合多项工作。关闭的权限立即收回，新增权限需成员再次确认。")
        }
    }
    private var memberList: some View {
        Section {
            ForEach(members) { seat in
                AppointmentCard(seat:seat,manager:true) { await load() }
            }
            if members.isEmpty && !loading {
                UniFeedback {
                    Label { Text("还没有成员") } icon: { ServiceGlyph(.people, size: 20) }
                } description: { Text("在职位下邀请同学，对方确认后才会获得权限。") }
                  actions: { Button("去职位页") { tab = 1 } }
            }
        }
    }
    private var eventList: some View {
        Section(duty == nil ? "近期活动" : "本届组织活动") {
            if duty?.active() == true {
                Button { sheet = .findEvents } label: {
                    Label { Text("查找组织活动") } icon: { ServiceGlyph(.search, size: 20) }
                        .frame(minHeight:44)
                }.accessibilityIdentifier("activity.team.search")
            }
            ForEach(events) { event in
                UniNavigationLink {
                    // Always fetch the current role for this event before exposing any management actions.
                    ActivityDetailView(activityID:event.id,showsClose:false) { updated in
                        guard visible, updated.teamId == organization.id, updated.id == event.id else { return }
                        if let index = events.firstIndex(where: { $0.id == updated.id }) { events[index] = updated }
                    }
                } label: {
                    VStack(alignment:.leading,spacing:8) {
                        Text(event.title).font(.headline).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal:false,vertical:true)
                        Label(ActivityTime.range(event.startsAt,event.endsAt),systemImage:"calendar")
                            .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                        Label("\(event.phaseLabel) · \(event.location)",systemImage:"mappin.and.ellipse")
                            .font(.footnote).foregroundStyle(UniColor.secondary)
                        if event.allows(.roster) || event.allows(.checkin) {
                            Text(event.allows(.roster) ? "进入活动查看报名名单" : "进入活动出示签到码")
                                .font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
                        }
                    }.padding(.vertical,6)
                }.accessibilityIdentifier("team.event.\(event.id)")
            }
            if events.isEmpty && !loading { Text("暂无活动").foregroundStyle(.secondary) }
        }
    }
    @MainActor private func clearPages() {
        generation += 1
        events = []; positions = []; members = []
        cursor = nil; archive = nil; problem = nil; loading = false
        verified = nil
        expiration = nil
    }

    @MainActor private func revalidateForm() async {
        verified = nil
        await load()
    }
    @MainActor private func load(more: Bool = false, review: Bool = false) async {
        guard phase == .active, auth.isAuthenticated, !more || (visible && !loading && cursor != nil) else { return }
        generation += 1
        let key = generation, request = watcher
        func current() -> Bool { key == generation && request == watcher && !Task.isCancelled }
        loading = true
        problem = nil
        defer { if key == generation { loading = false } }
        do {
            let api = APIClient.shared
            let right = try await api.capabilities().currentTeams.first {
                $0.id == organization.id && $0.schoolId == request.viewer.school
            }
            guard current() else { return }
            let changed = right != duty
            if changed {
                verified = nil
                sheet = nil
                archive = nil
                events = []; members = []; positions = []; cursor = nil
            }
            duty = right
            if !leader && tab != 0 { clearPages(); tab = 0; return }
            if review && !changed && visible && tab == 0 { return }
            let append = more && !changed
            let next = append ? cursor : nil
            if leader && tab == 1 {
                let result = try await api.teamPositions(team:organization.id,cursor:next)
                guard current() else { return }
                let known = Set(positions.map(\.id))
                positions = append ? positions + result.items.filter { !known.contains($0.id) } : result.items
                cursor = result.hasMore ? result.nextCursor : nil
                // The service caps a term at 20 jobs, so the first page contains every live version.
                if let job = sheet?.job, !positions.contains(where:{ $0.id == job.id && $0.version == job.version }) {
                    sheet = nil
                }
                if let job = archive, !positions.contains(where:{ $0.id == job.id && $0.version == job.version && $0.vacant }) {
                    archive = nil
                }
            } else if leader && tab == 2 {
                let result = try await appointments(team:organization.id,cursor:next,visible:append ? 0 : members.count)
                guard current() else { return }
                let known = Set(members.map(\.id))
                members = append ? members + result.0.filter { !known.contains($0.id) } : result.0
                cursor = result.1
            } else {
                let result = try await api.teamActivities(team:organization.id,managing:right != nil,cursor:next)
                guard current() else { return }
                let known = Set(events.map(\.id))
                events = append ? events + result.items.filter { !known.contains($0.id) } : result.items
                cursor = result.hasMore ? result.nextCursor : nil
            }
            guard right?.active() != false else {
                clearPages(); sheet = nil; duty = nil
                problem = "任期已结束，请重新查看本届组织。"
                return
            }
            if tab != 2 { members = [] }
            if tab != 1 { positions = [] }
            if tab != 0 { events = [] }
            members.removeAll { !$0.currentTerm }
            expiration = ([right?.expiresAt].compactMap { $0 } + members.map(\.expiresAt))
                .compactMap { ActivityTime.parse($0) }.min()
            verified = request
        } catch {
            guard current() else { return }
            clearPages()
            if teamNeedsReview(error) || duty?.active() != true {
                duty = nil
                sheet = nil
            }
            problem = error.localizedDescription
        }
    }

    @MainActor private func archivePosition(_ position: TeamPosition) async {
        guard visible, leader, !archiving, position.vacant, positions.contains(position) else { return }
        let request = watcher
        archiving = true
        defer { archiving = false }
        do {
            try await APIClient.shared.archivePosition(team:organization.id,position:position)
            guard request == watcher else { return }
            await load()
        } catch {
            guard request == watcher else { return }
            if teamNeedsReview(error) { await revalidateForm() }
            else { problem = error.localizedDescription }
        }
    }
}

private enum TeamForm: Identifiable {
    case position(TeamPosition?), invite(TeamPosition), publish, findEvents
    var editsContent: Bool {
        if case .findEvents = self { return false }
        return true
    }
    func permitted(by duty: StudentDuty?) -> Bool {
        guard let duty, duty.active() else { return false }
        switch self {
        case .publish: return duty.allows(.publish)
        case .findEvents: return true
        case .position, .invite: return duty.leader
        }
    }
    var job: TeamPosition? {
        switch self {
        case .position(let position): return position
        case .invite(let position): return position
        case .publish, .findEvents: return nil
        }
    }
    var id: String {
        switch self {
        case .position(let job): return "position-\(job?.id ?? 0)"
        case .invite(let job): return "invite-\(job.id)"
        case .publish: return "publish"
        case .findEvents: return "events"
        }
    }
}

private struct TeamPublication: View {
    let duty: StudentDuty
    let recheck: @MainActor () async -> Void
    @Environment(AuthStore.self) private var auth
    @State private var profile: ActivityOrganizerProfile?
    @State private var error: String?
    var body: some View {
        Group {
            if let profile, profile.canPublish {
                CreateActivityView(profile:profile, team:duty)
            } else {
                SchoolSheet {
                    Group {
                        if let error { UniErrorState(error) { Task { await load() } } }
                        else { UniBusy("正在确认发布范围") }
                    }.navigationTitle("发布活动").navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .task { if profile == nil { await load() } }
    }

    @MainActor private func load() async {
        let viewer = TeamViewer(auth)
        guard duty.allows(.publish), duty.schoolId == viewer.school else {
            error = "当前任职不能发布这届组织的活动。"
            await recheck()
            return
        }
        error = nil
        do {
            let result = try await APIClient.shared.teamOrganizerProfile(duty.id)
            guard !Task.isCancelled, viewer == TeamViewer(auth) else { return }
            if result.canPublish && duty.active() { profile = result }
            else { error = "活动发布权限已变化，请返回组织查看。"; await recheck() }
        } catch {
            guard !Task.isCancelled, viewer == TeamViewer(auth) else { return }
            self.error = error.localizedDescription
            if teamNeedsReview(error) { await recheck() }
        }
    }
}
