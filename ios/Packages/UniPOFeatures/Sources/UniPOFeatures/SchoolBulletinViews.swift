import SwiftUI
import UniPOCore
import UniPOUI

struct SchoolCalendarSection: View {
    @Environment(AuthStore.self) private var auth
    @State private var calendar: AcademicCalendar?
    @State private var failure: String?

    var body: some View {
        if let id = auth.profile?.schoolId {
            Section("本校校历") {
                if let calendar, calendar.schoolId == id {
                    if calendar.events.isEmpty { Text("学校还没有录入校历。可以先记录自己的日程。") }
                    ForEach(calendar.events) { event in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(event.title).font(.headline)
                            Text(event.startsOn == event.endsOn ? event.startsOn : "\(event.startsOn) 至 \(event.endsOn)")
                                .font(.subheadline)
                            if let url = URL(string: event.sourceUrl), url.scheme?.lowercased() == "https" {
                                Link(event.sourceName, destination: url).frame(minHeight: 44)
                            }
                        }
                    }
                } else if let failure {
                    UniErrorState(failure) { Task { await load() } }
                } else { UniBusy() }
            }.task(id: id) { await load() }
        }
    }

    private func load() async {
        failure = nil
        do {
            let value = try await APIClient.shared.academicCalendar()
            if !Task.isCancelled && value.schoolId == auth.profile?.schoolId { calendar = value }
        } catch { if !Task.isCancelled { failure = "校历暂时无法加载，本机记录仍可使用。" } }
    }
}

struct SchoolBulletinsView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var search: String
    @State private var shelf = BulletinShelf.all
    @Environment(\.scenePhase) private var phase
    @State private var window = BulletinWindow()
    @State private var loadedQuery: Request?
    @State private var refreshID = UUID()
    @State private var creating = false
    @State private var calendarOpen = false
    @State private var applicationFor: String?
    @State private var returnPages = 1
    @State private var loading = false
    @State private var error: String?
    @State private var generation = UUID()
    @State private var loadedFor = ""

    init(term:String = "", shelf:BulletinShelf = .all) {
        _search=State(initialValue:term)
        _shelf=State(initialValue:shelf)
    }

    private var identity: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    private struct Request: Equatable {
        let identity: String
        let shelf: BulletinShelf
        let text: String
    }

    private struct Reload: Equatable {
        let request: Request
        let refreshID: UUID
    }

    private var request: Request {
        Request(identity:identity,shelf:shelf,text:search.trimmingCharacters(in:.whitespacesAndNewlines))
    }

    var body: some View {
        Group {
            if auth.isAuthenticated {
                VStack(spacing:0) {
                    filters
                    let dates = window.items.compactMap { BulletinDraft.parse($0.deadline) }
                    TimelineView(CampusReadingTimeline(deadlines:dates)) { clock in
                        rows(at:max(clock.date,Date()))
                    }
                }
                .uniSearchBar(text: $search, prompt: "搜通知、来源和对象，空格分词")
                .task(id:Reload(request:request,refreshID:refreshID)) {
                    guard phase == .active else { return }
                    let entering = request
                    if loadedFor != identity {
                        let changed = !loadedFor.isEmpty
                        generation = UUID()
                        window = BulletinWindow()
                        loadedQuery = nil
                        returnPages = 1
                        creating = false
                        loading = false
                        error = nil
                        loadedFor = identity
                        if changed { search = "" }
                        if shelf == .feedback { shelf = .all }
                        guard request == entering else { return }
                    }
                    let restoring = loadedQuery == entering
                    if !restoring {
                        loadedQuery = nil
                        error = nil
                    }
                    if !entering.text.isEmpty && !restoring {
                        do { try await Task.sleep(nanoseconds:300_000_000) } catch { return }
                    }
                    guard !Task.isCancelled, entering == request else { return }
                    await load(restore:restoring)
                }
                .onChange(of:phase) { _, newValue in
                    if newValue == .background {
                        generation = UUID()
                        returnPages = loadedQuery == request ? max(1,window.pages) : 1
                        window = BulletinWindow()
                        loading = false; creating = false; error = nil
                    }
                    if newValue == .active { refreshID = UUID() }
                }
                .onReceive(NotificationCenter.default.publisher(for:.unipoBulletinChanged)) { _ in
                    refreshID = UUID()
                }
            } else {
                UniEmptyState(icon:"megaphone",title:"登录后查看本校通知",
                    message:"每条通知都可查看出处和更正记录。",actionTitle:"登录") { auth.requireLogin() }
            }
        }
        .navigationTitle("本校通知")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if auth.isAuthenticated {
                UniTopItem(placement:.topBarTrailing) {
                    bulletinOptions
                }
            }
            if loadedFor == identity && window.canEdit {
                UniTopItem(placement:.topBarTrailing) {
                    Button { creating = true } label: { Image(systemName:"square.and.pencil") }
                        .accessibilityLabel("发布校内通知")
                }
            }
        }
        .uniNavigationDestination(item:$applicationFor) { viewer in
            if auth.isAuthenticated && viewer == identity { GovernanceView() }
            else { UniFeedback("请重新确认当前校园身份", systemImage:"person.crop.circle.badge.questionmark") }
        }
        .fullScreenCover(isPresented:$creating,onDismiss:{ refreshID = UUID() }) {
            if loadedFor == identity && window.canEdit, let school = auth.profile?.schoolId {
                BulletinEditor(original:nil,school:school) { _ in }
            } else { CampusPageUnavailable("当前无法发布通知") }
        }
        .fullScreenCover(isPresented:$calendarOpen) { ToolsHubView(initial:.calendar).environment(auth) }
    }

    private var bulletinOptions: some View {
        let viewer = identity
        return UniMenu {
            UniMenuOption("我的日程", systemImage:"calendar") {
                if auth.isAuthenticated && viewer == identity { calendarOpen = true }
            }
            UniMenuOption("申请校园身份", systemImage:"person.badge.plus") {
                if auth.isAuthenticated && viewer == identity { applicationFor = viewer }
            }
        } label: { UniBarGlyph(.more) }.accessibilityLabel("通知选项")
    }

    private var filters: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:21) {
                ForEach(BulletinShelf.allCases.filter { $0 != .feedback || (window.canEdit && loadedFor == identity) },id:\.self) { tab in
                    Button { shelf = tab } label: {
                        Text(tab.title).font(.subheadline.weight(shelf == tab ? .bold : .medium))
                            .foregroundStyle(shelf == tab ? UniColor.ink : UniColor.secondary)
                            .padding(.vertical,12).frame(minHeight:44)
                            .uniTabMark(shelf == tab)
                    }
                    .buttonStyle(TactileButton(scale:0.98))
                    .accessibilityAddTraits(shelf == tab ? .isSelected : [])
                }
            }.uniTabRail(width: 23, bottom: 1).padding(.horizontal,18)
            .animation(still ? nil : UniMotion.change,value:shelf)
        }
    }

    private func bulletinLink(_ item: SchoolBulletin,at now: Date) -> some View {
        UniNavigationLink { BulletinReader(id:item.id) } label: { BulletinLine(item:item,now:now) }
            .accessibilityIdentifier("bulletin.open.\(item.id)")
    }

    private func rows(at now: Date) -> some View {
        let current = loadedFor == identity && loadedQuery == request
        let rows = shelf.readingOrder(current ? window.items : [],at:now,searching:!request.text.isEmpty)
        let featured = rows.filter { $0.rank < 2 }.map { $0.item }
        let regular = rows.filter { $0.rank >= 2 && $0.rank < 4 }.map { $0.item }
        let past = rows.filter { $0.rank >= 4 }.map { $0.item }
        return UniDirectory(.reading) {
            if shelf == .recorded {
                Text("办理记录仅自己可见。通知有变化时，请重新核对。").font(.footnote).foregroundStyle(UniColor.secondary)
            }
            if current && rows.isEmpty && !loading && error == nil && window.nextCursor == nil {
                UniEmptyState(icon:"megaphone",title:search.isEmpty ? "这里还没有通知" : "暂时没有相关通知",
                              message:shelf == .recorded ? "标记已办后可以回来查看或撤销。" : "请以教务处或学院原文为准。")
            }
            if !featured.isEmpty {
                Section("优先关注") {
                    ForEach(featured) { item in bulletinLink(item,at:now) }
                }
            }
            if !regular.isEmpty {
                Section {
                    ForEach(regular) { item in bulletinLink(item,at:now) }
                } header: { if !featured.isEmpty { Text("其他通知") } }
            }
            if !past.isEmpty {
                Section("已办与过往") {
                    ForEach(past) { item in bulletinLink(item,at:now) }
                }
            }
            if let error { UniErrorState(error) { Task { await load() } } }
            if loading || (!current && error == nil) { UniBusy() }
            else if current, let cursor = window.nextCursor {
                Button("加载更多") { Task { await load(cursor) } }.frame(minHeight:44)
            }
        }

        .refreshable { await load(restore:true) }
    }

    private func load(_ cursor:String? = nil,restore:Bool = false) async {
        let selected = request
        guard phase == .active, auth.isAuthenticated, selected.identity == loadedFor else { return }
        if cursor != nil && (loading || loadedQuery != selected || cursor != window.nextCursor) { return }
        let job = UUID()
        generation = job
        loading = true
        error = nil
        defer { if job == generation { loading = false } }
        do {
            let target = restore && selected == loadedQuery ? max(returnPages,window.pages) : 1
            var result = cursor == nil ? BulletinWindow() : window
            var next = cursor
            repeat {
                let response = try await APIClient.shared.bulletins(cursor:next,shelf:selected.shelf,search:selected.text)
                guard job == generation, selected == request, !Task.isCancelled else { return }
                try result.append(response,after:next)
                next = result.nextCursor
            } while next != nil && result.pages < target
            window = result
            returnPages = 1
            loadedQuery = selected
            if shelf == .feedback && !result.canEdit { shelf = .all }
        } catch {
            guard job == generation, selected == request, !Task.isCancelled else { return }
            if cursor == nil || window.canEdit {
                window = BulletinWindow()
                loadedQuery = nil
            }
            self.error = error.localizedDescription
            if shelf == .feedback { shelf = .all }
        }
    }
}

/// Wake at the next change in a visible label, even when a page is left open
/// over campus midnight in a different device time zone.
struct CampusReadingTimeline: TimelineSchedule {
    let deadlines: [Date]

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = BulletinDraft.schoolZone
        let events = Set(deadlines.flatMap { [$0,$0.addingTimeInterval(-86400),$0.addingTimeInterval(-3600)] }
            .filter { $0 > startDate }).sorted()
        let last = deadlines.max() ?? startDate
        return AnySequence {
            var index = 0
            var previous: Date?
            return AnyIterator<Date> {
                guard let old = previous else { previous = startDate; return startDate }
                guard old < last, index < events.count else { return nil }
                let nextMidnight = calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:old)) ?? last
                let next = min(nextMidnight,events[index])
                if next == events[index] { index += 1 }
                previous = next
                return next
            }
        }
    }
}

private struct BulletinByline: View {
    let item: SchoolBulletin
    var detail = false

    var body: some View {
        Label(item.sourceLabel,systemImage:item.official ? "checkmark.seal.fill" :
                item.publisherKind == "STUDENT" ? "person.2.fill" : "square.and.pencil")
            .font(detail ? .subheadline.weight(.medium) : .caption.weight(.medium))
            .foregroundStyle(item.official ? UniColor.link : UniColor.secondary)
            .fixedSize(horizontal:false,vertical:true)
    }
}

private struct BulletinDueStamp: View {
    let item: SchoolBulletin
    let now: Date
    let date: Date
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let stamp = BulletinDraft.compactDeadline(date)
        let layout = size >= .xLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:5))
                                     : AnyLayout(HStackLayout(spacing:9))
        return layout {
            clock(stamp.time)
            Text(stamp.day).font(.caption).foregroundStyle(UniColor.secondary)
        }
        .fixedSize(horizontal:false,vertical:true)
        .accessibilityElement(children:.combine)
    }

    private func clock(_ time:String) -> some View {
        let tint = date.timeIntervalSince(now) <= 3600 ? UniColor.danger : UniColor.link
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3))
                                              : AnyLayout(HStackLayout(spacing:7))
        return layout {
            // Keep the relative deadline visible even inside a link's label style.
            HStack(spacing:5) {
                Image(systemName:"clock").font(.footnote.bold()).accessibilityHidden(true)
                Text(item.timeLabel(at:now)).font(.footnote.bold())
            }
            Text(time).font(.headline.monospacedDigit())
        }
        .foregroundStyle(tint)
        .padding(.horizontal,10).padding(.vertical,5)
        .background(tint.opacity(0.09),in:RoundedRectangle(cornerRadius:10,style:.continuous))
        .layoutPriority(1)
    }
}

private struct BulletinLine: View {
    let item: SchoolBulletin
    let now: Date
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let state = item.status(at:now)
        let rank = item.rank(at:now)
        let featured = rank < 2
        let latest = state == "ACTIVE" || state == "INFO"
        let header = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:6))
            : AnyLayout(HStackLayout(spacing:9))
        return VStack(alignment:.leading,spacing:featured ? 10 : 7) {
            header {
                if item.emphasizePriority(at: now) {
                    Label("重要",systemImage:"flag.fill").font(.caption.bold())
                        .foregroundStyle(UniColor.link)
                        .padding(.horizontal,7).padding(.vertical,3)
                        .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:7,style:.continuous))
                        .layoutPriority(1)
                }
                BulletinByline(item:item)
                if item.following {
                    if type < .xxLarge { Spacer(minLength:0) }
                    Image(systemName:"bell.fill").font(.caption).foregroundStyle(UniColor.link).accessibilityLabel("已关注")
                }
            }
            Text(item.title).font(featured ? .title3.bold() : .headline)
                .foregroundStyle(latest ? UniColor.ink : UniColor.secondary)
                .lineSpacing(3).lineLimit(type.isAccessibilitySize ? nil : featured ? 3 : 2)
                .fixedSize(horizontal:false,vertical:true)
            if featured && !item.audience.isEmpty {
                Text(item.audience).font(.subheadline).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 2)
            }
            if state == "ACTIVE", let date = BulletinDraft.parse(item.deadline) {
                if item.checkedEdition {
                    Label("第 \(item.version) 版已办",systemImage:"checkmark.circle.fill").font(.footnote).foregroundStyle(UniColor.secondary)
                } else if rank == 0 {
                    if item.needsReview { Text("新版待核对").font(.footnote.bold()).foregroundStyle(UniColor.link) }
                    BulletinDueStamp(item:item,now:now,date:date)
                } else {
                    if item.needsReview { Text("新版待核对").font(.footnote.bold()).foregroundStyle(UniColor.link) }
                    let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) :
                        AnyLayout(HStackLayout(spacing:10))
                    layout {
                        Label(item.timeLabel(at:now),systemImage:"clock")
                            .font(featured ? .subheadline.bold() : .footnote.weight(.medium))
                            .foregroundStyle(UniColor.link)
                        Text(BulletinDraft.campusStamp(date)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            } else {
                Label(item.statusLabel(at:now),systemImage:state == "INFO" ? "info.circle" :
                        state == "REVIEW" ? "exclamationmark.circle" : "clock.arrow.circlepath")
                    .font(.footnote.weight(.medium)).foregroundStyle(state == "REVIEW" ? UniColor.inkSoft : UniColor.secondary)
            }
            if item.feedbackCount > 0 {
                Text("待核对的反馈 \(item.feedbackCount) 条").font(.footnote).foregroundStyle(UniColor.link)
            }
        }.padding(.vertical,featured ? 10 : 5)
    }
}

extension Notification.Name {
    static let unipoBulletinChanged = Notification.Name("unipo.campus.bulletin.changed")
}

struct BulletinReader: View {
    let id: String
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var detail: BulletinDetail?
    @State private var working = false
    @State private var editing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var feedback = BulletinFeedbackDraft()
    @State private var feedbackJob: UUID?
    @State private var feedbackReceipt = 0
    @State private var discardCorrection = false
    @FocusState private var writingCorrection: Bool
    @State private var failure: String?
    @State private var loadedFor = ""
    @State private var generation = UUID()
    @State private var classAtDeadline = false
    @State private var localAlertIssue: String?
    private var identity: String { "\(id):\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)" }

    private var hasCorrection: Bool {
        loadedFor == identity && feedback.belongs(to:id,owner:identity)
    }

    private var canResume: Bool {
        hasCorrection && detail != nil && detail?.current.state != "WITHDRAWN"
    }

    var body: some View {
        // The same reader can be pushed from the directory or opened in a
        // standalone SchoolSheet. Neither route should bypass this decision.
        page
            .managesSchoolClose(hasCorrection)
            .uniBackProtected(hasCorrection)
            .interactiveDismissDisabled(hasCorrection)
            .toolbar {
                if hasCorrection {
                    UniTopItem(placement:.topBarLeading) {
                        UniBarButton(.back) {
                            guard hasCorrection, !working, phase == .active else { return }
                            discardCorrection = true
                        }
                        .disabled(working)
                        .accessibilityIdentifier("bulletin.correction.back")
                    }
                }
            }
            .uniConfirmationDialog("放弃这条纠错反馈？",isPresented:$discardCorrection,titleVisibility:.visible) {
                Button("放弃反馈并返回",role:.destructive) {
                    guard discardCorrection, hasCorrection, !working, phase == .active else { return }
                    feedback = BulletinFeedbackDraft()
                    dismiss()
                }
                Button(canResume ? "继续填写" : "留在此页",role:.cancel) {
                    if canResume, !working, phase == .active { writingCorrection = true }
                }
            } message: {
                Text("反馈还没有提交，返回后不会保留这段文字。")
            }
            .onChange(of:feedback) { _,_ in discardCorrection = false }
    }

    private var page: some View {
        Group {
            if loadedFor == identity, let detail {
                let date = BulletinDraft.parse(detail.current.deadline)
                TimelineView(CampusReadingTimeline(deadlines:[date].compactMap { $0 })) { clock in
                    reader(detail,at:max(clock.date,Date()))
                }
            } else if let failure {
                if hasCorrection {
                    UniDirectory(.reading) {
                        readOnlyCorrection(failure)
                        Button("重新加载通知") { Task { await refresh() } }.frame(minHeight:44)
                    }
                } else {
                    UniErrorState(failure) { Task { await refresh() } }
                }
            } else { UniBusy() }
        }
        .navigationTitle("通知详情").navigationBarTitleDisplayMode(.inline)
        .task(id:identity) {
            if loadedFor != identity {
                discardCorrection = false
                feedback = BulletinFeedbackDraft()
                feedbackJob = nil
                feedbackReceipt = 0
                writingCorrection = false
                editing = false
                detail = nil
                failure = nil
                generation = UUID()
                working = false
            }
            await refresh()
        }
        .onChange(of:phase) { _, value in
            if value != .active { discardCorrection = false }
            if value == .background {
                generation = UUID()
                working = false; editing = false; detail = nil; failure = nil
                feedback = BulletinFeedbackDraft()
                feedbackJob = nil
                writingCorrection = false
            }
            if value == .active && !editing && !working { Task { await refresh() } }
        }
        .onDisappear {
            discardCorrection = false
            generation = UUID()
            working = false
            feedbackJob = nil
        }
        .fullScreenCover(isPresented:$editing) {
            if loadedFor == identity, let current = detail, current.canEdit, let school = auth.profile?.schoolId {
                let previous = identity
                BulletinEditor(original:current.current,school:school) { result in
                    if identity == previous { accept(result,changed:true) }
                }
            } else { CampusPageUnavailable("当前无法编辑通知") }
        }
    }

    private func reader(_ record:BulletinDetail,at now:Date) -> some View {
        let item = record.current
        let state = item.status(at:now)
        let active = state == "ACTIVE"
        return UniDirectory(.reading) {
            Section {
                BulletinHeading(item:item,now:now,hasClass:classAtDeadline)
                if item.version > 1 || (!active && state != "INFO") {
                    Text("更新  ·  " + item.changeNote).font(.subheadline).foregroundStyle(UniColor.secondary)
                }
                if let recorded = item.completedVersion, recorded > 0 {
                    personalRecord(item,active:active,recorded:recorded)
                }
            }
            if state != "WITHDRAWN" || record.canEdit {
                Section(state == "INFO" ? "通知内容" : active ? "如何办理" : "原文说明（仅供查阅）") {
                    Text(item.instructions).lineSpacing(5).foregroundStyle(UniColor.ink).textSelection(.enabled)
                }
                Section("核对依据") {
                    Text(item.evidence).lineSpacing(4).foregroundStyle(UniColor.inkSoft).textSelection(.enabled)
                    let topics = GuideQuestion(item.title).topics
                    if let topic = topics.first {
                        UniNavigationLink { GuideByID(id:topic) } label: {
                            Label("这件事对我有多重要？",systemImage:"book")
                        }
                    }
                    if active, let reminder = CampusAppointment.deadline(item,at:now)?.reminder, let owner = auth.profile?.id {
                        DiaryAlertButton(reminder:reminder)
                        UniNavigationLink { DiaryDay(day:reminder.date,owner:owner) } label: {
                            Label("在 UniPO 日历中查看",systemImage:"calendar")
                        }
                    }
                    if state != "WITHDRAWN" {
                        CardTrigger(link:.bulletin(item.id),title:item.title,detail:item.statusLabel(at:now) + " · 第 \(item.version) 版")
                    }
                }
            }
            if let localAlertIssue { Text(localAlertIssue).font(.footnote).foregroundStyle(UniColor.secondary) }
            if state != "WITHDRAWN" {
                correction(item)
            } else if hasCorrection {
                readOnlyCorrection("通知已撤回，反馈无法提交。你仍可复制下面的文字。")
            }
            if record.canEdit {
                Section("编辑复核") {
                    ForEach(record.feedback.indices,id:\.self) { index in Text(record.feedback[index]) }
                    Button("更正、暂停或撤回") { editing = true }
                }
            }
            Section("修订记录") {
                ForEach(record.revisions,id:\.version) { revision in
                    VStack(alignment:.leading,spacing:4) {
                        Text("第 \(revision.version) 版 · \(revision.recordedAt.prefix(10))").font(.caption).foregroundStyle(.secondary)
                        if let name = revision.byline { Text(name).font(.caption.weight(.medium)).foregroundStyle(UniColor.secondary) }
                        Text(revision.changeNote).font(.subheadline)
                        if revision.version == item.completedVersion {
                            Text("你在本版标记过已办").font(.caption.bold()).foregroundStyle(UniColor.jade)
                        }
                    }
                }
            }
        }

        .disabled(working)
        .refreshable { await refresh() }
        .safeAreaInset(edge:.bottom,spacing:0) {
            if active || state == "INFO" || item.following {
                BulletinActions(item:item,active:active,
                    follow:{ Task { _ = await update { try await APIClient.shared.followBulletin(id:id,enabled:!item.following) } } },
                    record:{ save(item,completed:!item.checkedEdition) })
                    .disabled(working)
            }
        }
        .overlay(alignment:.top) {
            if working && feedbackJob == nil { UniBusy().padding(8).background(UniColor.surface,in:Capsule()) }
        }
    }

    private func personalRecord(_ item:SchoolBulletin,active:Bool,recorded:Int) -> some View {
        let current = item.checkedEdition
        let stamp = item.completedAt.flatMap(BulletinDraft.parse).map { BulletinDraft.campusStamp($0) + " 标记" }
        return VStack(alignment:.leading,spacing:6) {
            Label(current ? "第 \(recorded) 版已办" : active ? "新版待核对" : "曾办过第 \(recorded) 版",
                  systemImage:current ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                .foregroundStyle(current ? UniColor.jade : UniColor.gold).font(.headline)
            if let stamp { Text(stamp).font(.footnote).foregroundStyle(.secondary) }
            if !current && active {
                Text("你标记的是第 \(recorded) 版。请对照修订说明检查是否需要补办。").font(.subheadline)
            } else if current && item.following && active {
                Text("本版不再催办。后续变更仍会通知你。").font(.subheadline)
            }
            if !current || !active {
                Button("清除这条记录") { save(item,completed:false) }.frame(minHeight:44)
            }
        }
    }

    private func readOnlyCorrection(_ reason:String) -> some View {
        Section("未提交的反馈") {
            VStack(alignment:.leading,spacing:10) {
                Text(reason).font(.subheadline).foregroundStyle(UniColor.inkSoft)
                Text(verbatim:feedback.message).textSelection(.enabled)
                    .foregroundStyle(UniColor.ink)
            }
            .frame(maxWidth:.infinity,alignment:.leading).padding(15)
            .uniInsetCard(.neutral)
        }
    }

    private func showing(_ item:SchoolBulletin, owner:String) -> Bool {
        owner == identity && loadedFor == owner && phase == .active && !working
            && detail?.current.id == item.id && detail?.current.version == item.version
            && detail?.current.state != "WITHDRAWN"
    }

    private func correction(_ item:SchoolBulletin) -> some View {
        let owner = identity
        let text = Binding<String>(get:{
            owner == identity && loadedFor == owner ? feedback.message : ""
        }, set:{ value in
            guard showing(item,owner:owner) else { return }
            feedback.write(value,on:item,owner:owner)
        })
        return Section("向编辑纠错") {
            TextField("说明问题和出处，请勿填写个人资料",text:text,axis:.vertical)
                .focused($writingCorrection)
                .accessibilityIdentifier("bulletin.correction.input")
            if let version = feedback.version, version != item.version {
                VStack(alignment:.leading,spacing:6) {
                    Text("反馈写于第 \(version) 版，当前是第 \(item.version) 版。请先核对修订内容。")
                        .font(.subheadline).foregroundStyle(UniColor.inkSoft)
                    if version < item.version {
                        Button("已核对第 \(item.version) 版") {
                            guard showing(item,owner:owner) else { return }
                            feedback.confirmEdition(item,owner:owner)
                        }
                        .frame(minHeight:44).buttonStyle(.plain).font(.subheadline.bold())
                        .accessibilityIdentifier("bulletin.correction.review")
                    } else {
                        Button("重新加载通知") { Task { await refresh() } }
                            .frame(minHeight:44).buttonStyle(.plain)
                    }
                }
                .padding(14).uniInsetCard(.sun)
            }
            feedbackActions(item,owner:owner)
        }
    }

    private func feedbackActions(_ item:SchoolBulletin,owner:String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment:.leading,spacing:10))
            : AnyLayout(HStackLayout(spacing:12))
        let title = item.reported ? (hasCorrection ? "更新反馈" : "已提交") : "提交反馈"
        let ready = feedback.canSubmit(item,owner:owner)
        return layout {
            UniWritingMeter("反馈",text:feedback.message,limit:BulletinFeedbackDraft.limit)
                .frame(maxWidth:.infinity,alignment:.leading)
            Button { submitCorrection(item,owner:owner) } label: {
                UniCommitLabel(title,pending:feedbackJob != nil,receipt:feedbackReceipt)
            }
            .buttonStyle(.plain)
            .opacity(ready || feedbackJob != nil || item.reported ? 1 : 0.5)
            .disabled(!ready || feedbackJob != nil)
            .accessibilityIdentifier("bulletin.correction.submit")
        }
    }

    private func submitCorrection(_ item:SchoolBulletin,owner:String) {
        let submitted = feedback
        let previous = generation
        guard feedbackJob == nil, showing(item,owner:owner), submitted.canSubmit(item,owner:owner) else { return }
        let job = UUID()
        feedbackJob = job
        Task {
            defer { if feedbackJob == job { feedbackJob = nil } }
            guard feedbackJob == job, generation == previous, feedback == submitted,
                  showing(item,owner:owner) else { return }
            let accepted = await update {
                let result = try await APIClient.shared.correctBulletin(item,message:submitted.message)
                guard submitted.received(result.current,owner:owner) else {
                    throw ToolIssue("未能确认反馈状态，请重新加载通知。")
                }
                return result
            }
            guard let accepted, generation == accepted, feedbackJob == job,
                  owner == identity, feedback == submitted else { return }
            writingCorrection = false
            feedback = BulletinFeedbackDraft()
            feedbackReceipt &+= 1
        }
    }

    private func save(_ item:SchoolBulletin,completed:Bool) {
        Task { _ = await update { try await APIClient.shared.recordBulletin(item,completed:completed) } }
    }

    private func refresh() async {
        _ = await update(changed:false) { try await APIClient.shared.bulletin(id:id) }
    }

    private func accept(_ result:BulletinDetail,changed:Bool) {
        let current = result.current
        guard current.id == id else { return }
        if let file = AgendaReminderFile(auth), let target = AgendaReminders.Target(.bulletin(id)) {
            do {
                let event = CampusAppointment.deadline(current)
                try file.save {
                    $0.reconcile(target,date:event?.block.start,active:event?.completed == false,
                                 forget:!current.following || current.status(at:Date()) == "WITHDRAWN")
                }
                localAlertIssue = nil
            } catch { localAlertIssue = "本机提醒未更新。\(error.localizedDescription)" }
        }
        if current.status(at:Date()) == "ACTIVE", let due = BulletinDraft.parse(current.deadline), let owner = auth.profile?.id {
            classAtDeadline = ToolLibrary(owner:owner).shelf.timetable?.current.nextFocus(due)?.phase == .teaching
        } else { classAtDeadline = false }
        loadedFor = identity
        withAnimation(still || !changed ? nil : UniMotion.change) { detail = result }
        if changed { NotificationCenter.default.post(name:.unipoBulletinChanged,object:nil) }
    }

    // Only the accepted response owns its submitted text. An ignored, stale or
    // cancelled operation must never be interpreted as success by the editor.
    private func update(changed:Bool = true,_ action:() async throws -> BulletinDetail) async -> UUID? {
        guard !working, phase == .active, !Task.isCancelled else { return nil }
        let job = UUID()
        generation = job
        working = true
        failure = nil
        let owner = identity
        defer { if generation == job { working = false } }
        do {
            let result = try await action()
            guard generation == job, identity == owner, !Task.isCancelled else { return nil }
            guard result.current.id == id else { throw ToolIssue("通知已变化，请刷新核对") }
            accept(result,changed:changed)
            return job
        } catch {
            guard generation == job, identity == owner, !Task.isCancelled else { return nil }
            detail = nil
            editing = false
            failure = error.localizedDescription
            return nil
        }
    }
}

private struct BulletinHeading: View {
    let item: SchoolBulletin
    let now: Date
    let hasClass: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let source = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:6))
            : AnyLayout(HStackLayout(spacing:10))
        return VStack(alignment:.leading,spacing:14) {
            source {
                BulletinByline(item:item,detail:true)
                if type < .xxLarge { Spacer(minLength:0) }
                Text("第 \(item.version) 版").font(.caption).foregroundStyle(UniColor.secondary).layoutPriority(1)
            }
            VStack(alignment:.leading,spacing:8) {
                if item.emphasizePriority(at:now) {
                    Label("重要通知",systemImage:"flag.fill").font(.footnote.bold()).foregroundStyle(UniColor.link)
                }
                Text(item.title).font(.title2.bold()).lineSpacing(4).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("bulletin.detail.title")
            }
            statusPanel
            if item.state != "WITHDRAWN" {
                VStack(alignment:.leading,spacing:3) {
                    Text("原文  ·  " + item.sourceName + "  ·  " + item.publishedOn)
                        .font(.footnote).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                    if let url = item.source, let host = url.host {
                        Link(destination:url) {
                            Label("查看原文 · " + host,systemImage:"arrow.up.right.square")
                                .font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                                .foregroundStyle(UniColor.link).frame(minHeight:44)
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }.padding(.vertical,6)
    }

    private var statusPanel: some View {
        let state = item.status(at:now)
        let due = state == "ACTIVE" ? BulletinDraft.parse(item.deadline) : nil
        let urgent = !item.checkedEdition && (due.map { $0.timeIntervalSince(now) <= 3600 } ?? false)
        let tone: UniInsetAccent = due == nil ? (state == "INFO" ? .graphite : .neutral)
            : item.checkedEdition ? .aqua : urgent ? .rose : .peach
        let audience = type < .xxLarge ? AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:10))
                                      : AnyLayout(VStackLayout(alignment:.leading,spacing:4))
        return VStack(alignment:.leading,spacing:12) {
            if let due {
                HStack(spacing:12) {
                    if type < .xxLarge {
                        if item.checkedEdition {
                            UniInsetIcon("checkmark",accent:tone,size:42)
                        } else {
                            BulletinClock(deadline:due,tone:tone)
                        }
                    }
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.checkedEdition ? "本版已办" : urgent ? "即将截止" : item.timeLabel(at:now))
                            .font(.headline.bold()).foregroundStyle(tone.ink)
                        Text(BulletinDraft.campusStamp(due) + " 截止  ·  北京时间")
                            .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }
                if hasClass && !item.checkedEdition {
                    Label("截止时你有课，建议提前办理",systemImage:"calendar.badge.clock")
                        .font(.footnote.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                        .fixedSize(horizontal:false,vertical:true)
                }
            } else {
                VStack(alignment:.leading,spacing:5) {
                    Text(item.statusLabel(at:now)).font(.headline).foregroundStyle(UniColor.ink)
                    Group {
                        switch state {
                        case "WITHDRAWN": Text("发布者已撤回原文，请勿按原安排办理。")
                        case "INFO": Text("只需了解。关注后，内容有更新时会通知你。")
                        case "EXPIRED": Text("本期安排已结束，请查看最新原文。")
                        default: Text("正在核实内容。请先向发布单位确认。")
                        }
                    }.font(.subheadline).foregroundStyle(UniColor.inkSoft)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            if !item.audience.isEmpty {
                audience {
                    Text("适用对象").font(.footnote.weight(.medium)).foregroundStyle(UniColor.secondary)
                        .layoutPriority(1)
                    Text(item.audience).font(.subheadline).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal:false,vertical:true)
                }
                .accessibilityElement(children:.combine)
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading).padding(15)
        .uniInsetCard(tone,radius:21)
    }
}

private struct BulletinClock: View {
    let deadline: Date
    let tone: UniInsetAccent
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        var clock = Calendar(identifier:.gregorian)
        clock.timeZone = BulletinDraft.schoolZone
        let minutes = Double(clock.component(.minute,from:deadline))
        let hours = Double(clock.component(.hour,from:deadline) % 12)
        let hand = contrast == .increased ? UniColor.artInk : Color.white
        return ZStack {
            Circle().fill(tone.illustration)
                .shadow(color:tone.bright.opacity(0.24),radius:4,y:2)
            Circle().strokeBorder(.white.opacity(0.55),lineWidth:1)
            ForEach(0..<12,id:\.self) { tick in
                Capsule().fill(hand.opacity(tick.isMultiple(of:3) ? 0.88 : 0.43))
                    .frame(width:1.5,height:tick.isMultiple(of:3) ? 3.5 : 1.5)
                    .offset(y:-16.5).rotationEffect(.degrees(Double(tick) * 30))
            }
            Capsule().fill(hand).frame(width:3,height:10).offset(y:-4)
                .rotationEffect(.degrees(hours * 30 + minutes / 2))
            Capsule().fill(hand).frame(width:2,height:14).offset(y:-6)
                .rotationEffect(.degrees(minutes * 6))
            Circle().fill(hand).frame(width:4,height:4)
        }
        .frame(width:42,height:42)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct BulletinActions: View {
    let item: SchoolBulletin
    let active: Bool
    let follow, record: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let stack = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:9)) : AnyLayout(HStackLayout(spacing:12))
        return VStack(spacing:8) {
            Divider()
            if active {
                Text(item.checkedEdition ? "本版已办，停止催办。关注后仍会收到站内更新。" :
                     item.following ? "已关注变更，可在日历或本页调整本机提醒。" :
                     "关注后会收到站内更新。截止时间会显示在 UniPO 日历，不会自动开启本机提醒。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal,16)
                    .fixedSize(horizontal:false,vertical:true)
            }
            stack {
                Button(action:follow) {
                    Label(item.following ? "取消关注" : "关注变更",systemImage:item.following ? "bell.fill" : "bell.badge")
                        .frame(maxWidth:.infinity,minHeight:32)
                }
                .buttonStyle(UniAction()).tint(UniColor.blue)
                if active && item.progressRevision != nil {
                    Button(action:record) {
                        Label(item.checkedEdition ? "撤销已办" : item.needsReview ? "新版已办" : "标记已办",
                              systemImage:item.checkedEdition ? "arrow.uturn.backward" : "checkmark.circle")
                            .frame(maxWidth:.infinity,minHeight:32)
                            .contentTransition(still ? .identity : .opacity)
                            .animation(still ? nil : UniMotion.feedback, value: item.checkedEdition)
                    }.buttonStyle(UniAction(primary:true)).tint(item.checkedEdition ? UniColor.jadeFill : UniColor.actionFill)
                }
            }
            .font(.subheadline.bold()).buttonBorderShape(.capsule)
            .padding(.horizontal,16).padding(.bottom,8)
        }.background(UniColor.surface)
    }
}

struct BulletinEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    @State private var form: BulletinDraft
    @State private var publication: SentPublication?
    @State private var base: BulletinDraft?
    @State private var owner = ""
    @State private var name = ""
    @State private var local: PublicationCopy.Record?
    @State private var access: Access?
    @State private var confirmation = false
    @State private var restored = false
    @State private var warning: String?
    @State private var request = UUID()
    @State private var saving = false
    @State private var failure: String?
    let requested: PublicationCopy.Record?
    let school: Int64
    let slot: PublicationCopy.Slot
    let saved: (BulletinDetail) -> Void
    private struct Access {
        let official: Bool
        let publishers: [BulletinPublisher]
        let original: SchoolBulletin?
        let schoolName: String
        func signature(_ selection:Int64?) throws -> BulletinPublisher {
            try BulletinPublisher.signature(official:official,publishers:publishers,selected:selection)
        }
    }
    private var identity:String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }
    private var space:PrivateNotebook.Space? {
        guard let user = auth.profile, user.schoolId == school, school > 0 else { return nil }
        return .init(owner:user.id,school:school)
    }
    private var signature:BulletinPublisher? {
        try? access?.signature(form.publisherGrantId)
    }

    init(original: SchoolBulletin?,school:Int64,requested:PublicationCopy.Record? = nil,
         saved: @escaping (BulletinDetail) -> Void) {
        let draft = BulletinDraft(original,schoolId:school)
        _form = State(initialValue:draft)
        self.school = school
        self.requested = requested
        slot = requested?.value.slot ?? (original.map { .revision($0.id,$0.version) } ?? .bulletin)
        self.saved = saved
    }

    var body: some View {
        if let publication { PublicationLanding(receipt: publication) }
        else { editingPage }
    }

    private var editingPage: some View {
        NavigationStack {
            Group {
                if let access, owner == identity, space != nil {
                    editor(access)
                } else if let failure {
                    UniErrorState(failure) { Task { await prepare() } }
                } else { UniBusy("正在核对学校和署名…") }
            }
            .environment(\.timeZone, BulletinDraft.schoolZone)
            .navigationTitle(form.version == 0 ? "发布校内通知" : "修订校内通知").navigationBarTitleDisplayMode(.inline)
            .disabled(saving)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { dismiss() }.disabled(saving) }
                UniTopItem(placement: .confirmationAction) {
                    if saving { UniBusy() }
                    else {
                        Button("核对") { confirmation = true }
                            .disabled(!form.ready || signature == nil || access == nil || space == nil || owner != identity)
                    }
                }
            }
            .uniConfirmationDialog("确认\(form.state == "WITHDRAWN" ? "撤回通知" : "发布通知")？",
                                isPresented:$confirmation,titleVisibility:.visible) {
                if form.state == "WITHDRAWN" {
                    Button("确认撤回",role:.destructive) { Task { await save() } }
                } else {
                    Button(form.version == 0 ? "确认发布" : "发布新版本") { Task { await save() } }
                }
                Button("继续编辑",role:.cancel) {}
            } message: { Text(summary) }
        }
        .interactiveDismissDisabled(saving)
        .task { await prepare() }
        .onChange(of:identity) { _,_ in access = nil; request = UUID(); dismiss() }
        .onChange(of:form) { _,value in persist(value) }
        .onChange(of:phase) { _, next in
            if next == .background {
                persist(form)
                confirmation = false; access = nil; request = UUID(); dismiss()
            } else if next == .active && access == nil && failure == nil { Task { await prepare() } }
        }
    }

    private var summary:String {
        let state:String
        switch form.state {
        case "WITHDRAWN": state = "撤回"
        case "REVIEW": state = "暂停办理"
        case "INFO": state = "无办理期限 · \(BulletinDraft.campusStamp(form.deadline)) 复核"
        default: state = "\(BulletinDraft.campusStamp(form.deadline)) 截止"
        }
        return [name, signature?.label ?? "署名已失效",form.title,
                form.version == 0 ? "首次发布" : "第 \(form.version) 版 → 第 \(form.version + 1) 版",
                (form.highPriority ? "重要 · " : "") + state,form.changeNote].joined(separator:"\n")
    }

    private func publisherOptions(_ grants: Access) -> [(Int64?,String)] {
        var options: [(Int64?,String)] = []
        if let standard = try? grants.signature(nil), standard.grantId == 0 || form.publisherGrantId == nil {
            options.append((nil, standard.label))
        }
        let needsRenewal = signature == nil
        if needsRenewal { options.append((form.publisherGrantId, "请重新选择")) }
        for byline in grants.publishers {
            if needsRenewal && form.publisherGrantId == byline.grantId { continue }
            options.append((byline.grantId, byline.label))
        }
        return options
    }

    private var bulletinTypes: [(String,String)] {
        var states = [("ACTIVE","需办理"), ("INFO","无办理期限"), ("REVIEW","待复核，暂停办理")]
        if form.version != 0 { states.append(("WITHDRAWN","撤回")) }
        return states
    }

    private func editor(_ grants:Access) -> some View {
        UniEditor {
                Section {
                    Label(name,systemImage:"building.columns").font(.headline)
                    if restored { Label("已恢复本校草稿",systemImage:"doc.text").font(.footnote).foregroundStyle(.secondary) }
                    if let warning { Text(warning).foregroundStyle(UniColor.danger) }
                    if let failure { Text(failure).foregroundStyle(UniColor.danger) }
                    if !grants.publishers.isEmpty || form.publisherGrantId != nil {
                        UniSelectionField("发布署名", selection:$form.publisherGrantId, publisherOptions(grants),
                                          isEnabled:{ (try? grants.signature($0)) != nil })
                    } else { Text(signature?.label ?? "请核对署名") }
                    if signature == nil { Text("原署名已失效，请重新选择。").foregroundStyle(UniColor.danger) }
                } footer: {
                    Text("仅向本校发布。修改会保存在这台设备上，重新打开时核对学校、权限与版本。")
                }
                Section("通知内容") {
                    UniSelectionField("类型", selection:$form.state, bulletinTypes, inline:true)
                    Toggle("标为重要",isOn:$form.highPriority)
                    TextField("标题", text: $form.title)
                    TextField("面向的校区、专业及年级", text: $form.audience, axis: .vertical)
                    TextField(form.state == "INFO" ? "通知内容" : "办理步骤", text: $form.instructions, axis: .vertical)
                    TextField("核对依据", text: $form.evidence, axis: .vertical)
                }
                Section("原文与期限（北京时间）") {
                    TextField("原文发布机构", text: $form.sourceName)
                    TextField("HTTPS 原文地址", text: $form.sourceUrl).textInputAutocapitalization(.never).keyboardType(.URL)
                    UniDateField("原文发布日期", selection: $form.publishedOn, in: ...Date(), displayedComponents: .date)
                    if form.state == "ACTIVE" || form.state == "INFO" {
                        UniDateField(form.state == "INFO" ? "下次复核" : "截止时间", selection: $form.deadline)
                    }
                    if form.state == "INFO" {
                        Text("到期转为待核实。学生可以关注内容更新，不生成待办和截止提醒。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("公开说明") {
                    TextField("公开的修订说明", text: $form.changeNote, axis: .vertical)
                    if !form.ready { Text("请填完所有字段，核对原文地址和截止或复核时间。").font(.footnote) }
                    if form.version > 0 { Text("基于第 \(form.version) 版修订").font(.footnote) }
                }
        }
    }

    private func verify(_ ticket:UUID) async throws -> Access {
        guard ticket == request, owner == identity, space != nil, phase == .active, !Task.isCancelled else {
            throw ToolIssue("当前身份已变化。")
        }
        let calendar = try await APIClient.shared.academicCalendar()
        guard ticket == request, owner == identity, calendar.schoolId == school,
              !calendar.schoolName.isEmpty, !Task.isCancelled, phase == .active else {
            throw ToolIssue("学校已变化，请回到起草学校核对原稿。")
        }
        let checked: Access
        switch slot {
        case .bulletin:
            let page = try await APIClient.shared.bulletins()
            guard page.canEdit else { throw ToolIssue("当前没有发布权限。") }
            checked = Access(official:page.authority,publishers:page.publishers ?? [],original:nil,schoolName:calendar.schoolName)
        case .revision(let id,let version):
            let detail = try await APIClient.shared.bulletin(id:id)
            guard detail.canEdit else { throw ToolIssue("当前没有修订权限。") }
            guard detail.current.id == id, detail.current.version == version else {
                throw ToolIssue("通知已有更新，请核对新版。原稿仍保留在本机。")
            }
            checked = Access(official:detail.authority,publishers:detail.publishers ?? [],original:detail.current,schoolName:calendar.schoolName)
        default: throw ToolIssue("草稿类型有误。")
        }
        guard ticket == request, owner == identity, space != nil, !Task.isCancelled, phase == .active else {
            throw ToolIssue("当前身份已变化。")
        }
        return checked
    }

    private func prepare() async {
        guard let space, phase == .active else { return }
        let ticket = UUID()
        request = ticket
        failure = nil
        owner = identity
        do {
            let checked = try await verify(ticket)
            let record = try PublicationCopy.restore(slot,space:space,requested:requested,in:.shared)
            var draft = form
            if case .bulletin(let existing,_)? = record?.value {
                draft = existing
                restored = true
            } else if let standard = try? checked.signature(nil),standard.grantId > 0 {
                draft.publisherGrantId = standard.grantId
            }
            try draft.verify(school:school,original:checked.original)
            local = record
            name = checked.schoolName
            form = draft
            base = draft
            access = checked
        } catch {
            if request == ticket && identity == owner && !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func persist(_ draft:BulletinDraft) {
        guard let space, owner == identity, !saving, access != nil, let base, draft != base else { return }
        do {
            if draft.hasContent {
                local = try PublicationCopy.bulletin(draft,school:name).save(space,previous:local,in:.shared)
            } else if let local {
                try PrivateNotebook.shared.remove(local,space:space,shelf:.publications)
                self.local = nil
            }
            self.base = draft
            warning = nil
        } catch { warning = "本机草稿已有修改或空间不足，当前内容尚未保存。" }
    }

    private func save() async {
        guard !saving, let space, let signature, owner == identity, form.ready, phase == .active else { return }
        persist(form)
        let ticket = request
        let draft = form
        let copy = local
        saving = true
        defer { saving = false }
        do {
            let checked = try await verify(ticket)
            try draft.verify(school:school,original:checked.original)
            guard checked.schoolName == name, try checked.signature(draft.publisherGrantId) == signature else {
                throw ToolIssue("学校或署名已变化，请重新打开草稿核对。")
            }
            if let copy { _ = try PublicationCopy.restore(slot,space:space,requested:copy,in:.shared) }
            let result = try await APIClient.shared.saveBulletin(draft)
            guard request == ticket, owner == identity, phase == .active, !Task.isCancelled else { return }
            guard result.current.id == draft.id, result.current.version > 0,
                  result.current.version - 1 == draft.version else {
                throw ToolIssue("通知版本与提交内容不一致，请先回到列表核对。")
            }
            if let copy { try? PrivateNotebook.shared.remove(copy,space:space,shelf:.publications) }
            NotificationCenter.default.post(name:.unipoBulletinChanged,object:nil)
            saved(result)
            if draft.version == 0 && draft.state != "WITHDRAWN" && result.current.state != "WITHDRAWN" {
                publication = SentPublication(.bulletin(result.current.id), in: auth)
            } else {
                dismiss()
            }
        } catch {
            if request == ticket && owner == identity && phase == .active { failure = error.localizedDescription }
        }
    }
}
