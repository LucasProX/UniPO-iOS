import SwiftUI
import UniPOCore
import UniPOUI

// MARK: - 报名名单

/// 组织者管理报名：审核、补签、撤销作弊签到。所有动作以服务端返回为准，失败保留原状态并提示。
struct ActivityRosterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still
    let activity: ActivityView

    @State private var filter: String
    init(activity: ActivityView, pending: Bool = false) {
        self.activity = activity
        _filter = State(initialValue: pending && activity.requireApproval ? "pending" : "all")
    }
    @State private var window = ActivityRosterWindow()
    @State private var owner: TeamViewer?
    @State private var visible: ActivityWatch?
    @State private var observing: ActivityWatch?
    @State private var loadedFilter: String?
    @State private var searchText = ""
    @State private var loadedSearch = ActivityFilters()
    private var search: ActivityFilters { ActivityFilters(searchText) }
    private var watch: ActivityWatch {
        ActivityWatch(viewer:TeamViewer(auth),phase:phase,slot:"\(activity.id)-\(filter)",filters:search)
    }
    private var verified: Bool { visible == watch && phase == .active && auth.isAuthenticated }
    private var page: ActivityRosterPage? { verified ? window.page : nil }
    private var entries: [ActivityRosterEntry] { verified ? window.entries : [] }
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var busyID: Int64?
    @State private var operation: UUID?
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    @State private var generation = 0
    @State private var removal: ActivityRosterEntry?
    @State private var removalReason = ""
    @State private var revokeTarget: ActivityRosterEntry?
    @State private var revokeReason = ""

    private var filters: [(String, String)] {
        var items = [("all", "全部"), ("registered", "已报名"), ("waitlisted", "候补"), ("checked_in", "已签到")]
        if activity.requireApproval { items.insert(("pending", "待审核"), at: 1) }
        return items
    }

    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                CampusKeywordField(text:$searchText,prompt:"搜索昵称或公开 ID",sensitive:true)
                    .padding(.horizontal,18).padding(.vertical,6).disabled(busyID != nil)
                ActivityTabs(tabs:filters,selection:$filter).disabled(busyID != nil)
                Divider()
                roster
            }
            .background(UniColor.surface)
            .navigationTitle("报名名单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarTrailing) {
                    UniBarButton(.close) { dismiss() }.disabled(busyID != nil)
                        .accessibilityIdentifier("activity.roster.close")
                }
            }
            .refreshable { if busyID == nil { await load(more: false) } }
            .task(id:watch) { [snapshot = watch] in await observeRoster(snapshot) }
            .fullScreenCover(item: Binding(get: { verified ? removal : nil }, set: { if verified { removal = $0 } })) { entry in
                ActivityReasonSheet(title: "取消报名资格", subject: entry.nickname,
                    consequence: "原因会通知对方。取消后该同学无法再报名本场活动，空位将按候补顺序递补。",
                    limit: 160, reason: $removalReason) { reason in
                    Task { await disqualify(entry, reason: reason) }
                }
            }
            .fullScreenCover(item: Binding(get: { verified ? revokeTarget : nil }, set: { if verified { revokeTarget = $0 } })) { entry in
                ActivityReasonSheet(title: "撤销签到", subject: entry.nickname,
                    consequence: "原因会通知对方。签到后 24 小时内可撤销，经验和金币按实际发放数额扣回，无法再次签到。",
                    limit: 200, reason: $revokeReason) { reason in
                    Task { await perform(entry, "revoke-checkin", reason: reason) }
                }
            }
        }
        .interactiveDismissDisabled(busyID != nil)
        .privacySensitive()
        .overlay {
            if phase != .active || !auth.isAuthenticated || (owner != nil && owner != TeamViewer(auth)) {
                Color(uiColor:.systemBackground).ignoresSafeArea()
            }
        }
        .onChange(of:phase) { _,next in
            if next != .active { clearRoster() }
            if next == .background { searchText = ""; loadedSearch = ActivityFilters() }
        }
        .onChange(of:TeamViewer(auth)) { _,_ in
            clearRoster()
            searchText = ""
            loadedSearch = ActivityFilters()
            dismiss()
        }
        .onDisappear {
            // In compact height the reason sheet can take over the screen.
            // Its presenter still owns the row and the text being edited.
            guard removal == nil, revokeTarget == nil else { return }
            clearRoster()
            observing = nil
            loadedSearch = ActivityFilters()
            searchText = ""
        }
    }

    private var roster: some View {
        List {
                if let page {
                    summary(page)
                        .listRowSeparator(.hidden)
                        .listRowBackground(UniColor.surface)
                }
                if let problem = search.problem {
                    Text(problem).font(.subheadline).foregroundStyle(UniColor.danger).listRowSeparator(.hidden)
                } else if let errorMessage, observing == watch {
                    if verified {
                        Text(errorMessage).uniFont(13, weight: .semibold).foregroundStyle(UniColor.danger)
                    } else {
                        UniErrorState(errorMessage) { Task { await load(more: false) } }
                            .listRowSeparator(.hidden)
                    }
                }
                if entries.isEmpty, errorMessage == nil, search.problem == nil {
                    if isLoading || !verified {
                        UniLoadingState("正在核对名单…").listRowSeparator(.hidden)
                    } else if page?.hasMore != true {
                        Text(search.isFiltering ? "这个分组里没有匹配的同学" : filter == "pending" ? "没有待审核的申请" : "这一栏还没有同学")
                            .uniFont(14).foregroundStyle(UniColor.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 32).listRowSeparator(.hidden)
                    }
                }
                ForEach(entries) { entry in
                    if entry.profileAvailable {
                        row(entry).disabled(busyID != nil)
                            .listRowSeparatorTint(UniColor.mist).listRowBackground(UniColor.surface)
                    } else {
                        Label("资料暂不可用",systemImage:"person.crop.circle.badge.questionmark")
                            .font(.subheadline).foregroundStyle(.secondary).frame(minHeight:44)
                            .listRowBackground(UniColor.surface)
                            .accessibilityIdentifier("activity.roster.unavailable")
                    }
                }
                if page?.hasMore == true {
                    Button(search.isFiltering ? "查看更多匹配结果" : "加载更多") { Task { await load(more: true) } }
                        .frame(maxWidth: .infinity,minHeight:44)
                        .disabled(isLoading || busyID != nil)
                }
        }
        .listStyle(.plain).scrollDismissesKeyboard(.immediately)
        .scrollContentBackground(.hidden).background(UniColor.surface)
        .id(filter).id(search)
    }

    private func summary(_ page: ActivityRosterPage) -> some View {
        let columns = type >= .accessibility3 ? 1 : type >= .xxLarge ? 2 : (activity.requireApproval ? 4 : 3)
        let time = ActivityTime.range(activity.startsAt, activity.endsAt)
        return VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:7) {
                Text(activity.title).font(.title3.weight(.semibold)).foregroundStyle(UniColor.ink)
                    .fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("activity.roster.summary")
                if !time.isEmpty {
                    Label(time,systemImage:"calendar")
                        .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                if !activity.location.isEmpty {
                    Label(activity.location,systemImage:"mappin.and.ellipse")
                        .font(.footnote).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            if search.isFiltering {
                Text("整场活动统计").font(.caption).foregroundStyle(UniColor.secondary)
            }
            if page.canManage != true {
                let labels = [StudentPower.review, .disqualify].filter { page.allows($0) }.map(\.label)
                Label(labels.isEmpty ? "仅可查看名单" : "可" + labels.joined(separator: "、"),
                      systemImage: labels.isEmpty ? "eye" : "person.crop.circle.badge.checkmark")
                    .font(.footnote).foregroundStyle(UniColor.link)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:0),spacing:6),count:columns),
                      alignment:.leading, spacing:10) {
                if activity.requireApproval {
                    stat("待审核",page.pendingCount,highlight:page.pendingCount > 0)
                }
                stat("已报名",page.registeredCount)
                stat("候补",page.waitlistCount)
                stat("已签到",page.checkedInCount)
            }
            .padding(.vertical,14).padding(.horizontal,8)
            .background(UniColor.paper,in:RoundedRectangle(cornerRadius:UniRadius.button,style:.continuous))
        }.padding(.top,10).padding(.bottom,5)
    }

    private func stat(_ title:String, _ value:Int, highlight:Bool = false) -> some View {
        let layout = type >= .accessibility3 ? AnyLayout(HStackLayout(spacing:12)) : AnyLayout(VStackLayout(spacing:4))
        return layout {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(highlight ? UniColor.link : UniColor.secondary)
            Text("\(value)").font(.system(.title3,design:.rounded,weight:.semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(highlight ? UniColor.link : UniColor.ink)
                .contentTransition(still ? .identity : .numericText())
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func row(_ entry: ActivityRosterEntry) -> some View {
        let stacked = type >= .xxLarge || page?.canReview(entry) == true
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 11)) :
            AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            HStack(alignment:.top,spacing:12) {
                UniAvatar(url: entry.avatarUrl, name: entry.nickname, size: 40, shape: .circle)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.nickname).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                    let note = detail(entry)
                    if !note.isEmpty {
                        Text(note).uniFont(13).foregroundStyle(UniColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if busyID == entry.id {
                UniBusy()
            } else {
                actions(entry)
                    .frame(maxWidth: stacked ? .infinity : nil, alignment: .trailing)
            }
        }
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func actions(_ entry: ActivityRosterEntry) -> some View {
        if entry.mine == true {
            Text("本人回避").font(.caption).foregroundStyle(.secondary)
        } else if page?.canReview(entry) == true {
            let choices = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:9)) : AnyLayout(HStackLayout(spacing:10))
            choices {
                Button { Task { await perform(entry,"reject") } } label: {
                    Text("拒绝").frame(maxWidth:.infinity,minHeight:24)
                }
                .buttonStyle(UniAction()).accessibilityHint("拒绝这份报名申请")
                .accessibilityIdentifier("activity.roster.reject.\(entry.id)")
                Button { Task { await perform(entry,"approve") } } label: {
                    Text("通过").frame(maxWidth:.infinity,minHeight:24)
                }
                .buttonStyle(UniAction(primary:true)).accessibilityHint("通过这份报名申请")
                .accessibilityIdentifier("activity.roster.approve.\(entry.id)")
            }
            .padding(.leading,type >= .xxLarge ? 0 : 52)
        } else if page?.canRevokeCheckin(entry) == true {
            UniMenu {
                if entry.revocable {
                    UniMenuOption("撤销签到", systemImage: "arrow.uturn.backward", role: .destructive) {
                        revokeReason = ""
                        revokeTarget = entry
                    }
                }
            } label: {
                Label("已签到", systemImage: "checkmark.circle.fill").uniFont(12, weight: .semibold).foregroundStyle(UniColor.blue)
                    .frame(minHeight: 44)
            }
            .disabled(!entry.revocable)
        } else if page?.canDisqualify(entry) == true || mayCheckIn(entry) {
            UniMenu {
                if mayCheckIn(entry) {
                    UniMenuOption("补签",systemImage:"checkmark.circle") { Task { await perform(entry,"checkin") } }
                }
                if page?.canDisqualify(entry) == true {
                    UniMenuOption("取消报名资格",systemImage:"person.crop.circle.badge.minus",role:.destructive) {
                        removalReason = ""
                        removal = entry
                    }
                }
            } label: {
                UniBarGlyph(.more, size: 20).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityLabel("管理" + entry.nickname + "的报名")
        } else {
            Text(entry.statusLabel).uniFont(12, weight: .semibold)
                .foregroundStyle(entry.checkinRevokedAt != nil ? UniColor.danger :
                                 entry.checkedInAt != nil ? UniColor.jade : UniColor.secondary)
                .fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
        }
    }

    private func detail(_ entry: ActivityRosterEntry) -> String {
        var parts = [entry.grade, entry.major ?? entry.college].compactMap { $0 }.filter { !$0.isEmpty }
        if entry.checkinRevokedAt != nil {
            if entry.mine == true { parts.append(entry.statusLabel) }
            if let reason = entry.revokeReason, !reason.isEmpty { parts.append(reason) }
        } else if let at = entry.checkedInAt {
            let method = entry.checkinMethod == "MANUAL" ? "补签" : entry.checkinMethod == "CODE" ? "签到码" : "扫码"
            parts.append("\(ActivityTime.short(at)) \(method)")
            if entry.rewardXpGranted > 0 { parts.append("+\(entry.rewardXpGranted) 经验") }
            if entry.rewardCoinsGranted > 0 { parts.append("+\(entry.rewardCoinsGranted) 金币") }
        } else if entry.mine == true || page?.canReview(entry) == true || page?.canDisqualify(entry) == true || mayCheckIn(entry) {
            parts.append(entry.statusLabel)
        }
        return parts.joined(separator: " · ")
    }

    private func mayCheckIn(_ entry: ActivityRosterEntry) -> Bool {
        guard entry.profileAvailable, page?.canManage == true, entry.mine == false, entry.status == "REGISTERED",
              entry.checkedInAt == nil, entry.checkinRevokedAt == nil, activity.phase != "CANCELLED",
              let start = ActivityTime.parse(activity.startsAt), let end = ActivityTime.parse(activity.endsAt) else { return false }
        let now = Date()
        return now >= start.addingTimeInterval(-1800) && now < end.addingTimeInterval(86400)
    }

    @MainActor private func clearRoster() {
        generation += 1
        operation = nil
        busyID = nil
        visible = nil
        window = ActivityRosterWindow()
        isLoading = false
        errorMessage = nil
        removal = nil
        removalReason = ""
        revokeTarget = nil
        revokeReason = ""
    }

    @MainActor private func observeRoster(_ snapshot: ActivityWatch) async {
        guard snapshot == watch, !Task.isCancelled else { return }
        observing = snapshot
        if owner != snapshot.viewer || loadedFilter != filter || loadedSearch != search || phase != .active || !auth.isAuthenticated {
            clearRoster()
        }
        if let owner, owner != snapshot.viewer { dismiss(); return }
        owner = snapshot.viewer
        guard phase == .active, auth.isAuthenticated else { return }
        loadedFilter = filter
        loadedSearch = search
        guard search.problem == nil else { return }
        if !search.text.isEmpty {
            do { try await Task.sleep(for:.milliseconds(300)) } catch { return }
        }
        guard !Task.isCancelled, snapshot == watch else { return }
        if busyID == nil { await load(more: false) }
        while !Task.isCancelled, snapshot == watch {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            if !isLoading, busyID == nil, page != nil { await load(more: false) }
        }
    }

    @MainActor private func load(more: Bool) async {
        let context = watch
        guard phase == .active, observing == context, auth.isAuthenticated, owner == context.viewer, loadedFilter == filter,
              loadedSearch == search, search.problem == nil, !Task.isCancelled,
              !more || (!isLoading && busyID == nil && page?.hasMore == true) else { return }
        generation += 1
        let snapshot = generation
        isLoading = true
        defer { if snapshot == generation { isLoading = false } }
        do {
            // 从首屏重取时沿着新游标走回原来的页深，整批成功后一次性更新，避免名单闪回第一页。
            var fresh = more ? window : ActivityRosterWindow()
            let goal = more ? window.depth + 1 : max(1, window.depth)
            repeat {
                let result = try await APIClient.shared.activityRoster(id:activity.id,filter:filter,
                    cursor:fresh.page?.nextCursor,text:context.filters.text)
                guard context == watch, generation == snapshot, !Task.isCancelled else { return }
                try fresh.append(result)
            } while fresh.depth < goal && fresh.page?.hasMore == true
            if let row = removal, !fresh.containsCurrent(row) || fresh.page?.canDisqualify(row) != true {
                removal = nil
                removalReason = ""
            }
            if let row = revokeTarget, !fresh.containsCurrent(row) || fresh.page?.canRevokeCheckin(row) != true {
                revokeTarget = nil
                revokeReason = ""
            }
            window = fresh
            visible = context
            errorMessage = nil
        } catch {
            guard generation == snapshot, context == watch, !Task.isCancelled else { return }
            visible = nil
            if teamNeedsReview(error) { clearRoster() }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "名单加载失败"
        }
    }

    @MainActor private func disqualify(_ entry: ActivityRosterEntry, reason: String) async {
        let message = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...160).contains(message.utf16.count) else { errorMessage = "请填写 160 字以内的原因"; return }
        guard let version = entry.eligibilityVersion, page?.canDisqualify(entry) == true else { return }
        await change(entry) {
            _ = try await APIClient.shared.revokeEligibility(activityID: activity.id, registrationID: entry.id,
                                                             version: version, reason: message)
        }
    }

    @MainActor private func perform(_ entry: ActivityRosterEntry, _ action: String, reason: String? = nil) async {
        let message = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case "revoke-checkin":
            guard page?.canRevokeCheckin(entry) == true else { return }
            guard message?.isEmpty == false else { errorMessage = "撤销签到需要填写原因"; return }
        case "approve", "reject": guard page?.canReview(entry) == true else { return }
        case "checkin": guard mayCheckIn(entry) else { return }
        default: return
        }
        await change(entry) {
            _ = try await APIClient.shared.rosterAction(activityID: activity.id, registrationID: entry.id,
                                                        action:action,reason:message,eligibilityVersion:entry.eligibilityVersion)
        }
    }

    @MainActor private func change(_ entry: ActivityRosterEntry, submit: () async throws -> Void) async {
        guard verified, entry.profileAvailable, busyID == nil, window.containsCurrent(entry) else { return }
        let context = watch
        let token = UUID()
        operation = token
        generation += 1
        isLoading = false
        busyID = entry.id
        defer { if operation == token { busyID = nil; operation = nil } }
        var problem: String?
        do { try await submit() }
        catch {
            guard operation == token, !Task.isCancelled, context == watch, owner == context.viewer else { return }
            problem = (error as? LocalizedError)?.errorDescription ?? "操作失败，请重试"
            if teamNeedsReview(error) { clearRoster(); errorMessage = problem; return }
        }
        guard operation == token, !Task.isCancelled, context == watch, owner == context.viewer else { return }
        await load(more: false)
        if let problem, operation == token, context == watch, verified { errorMessage = problem }
    }
}

// MARK: - 编辑活动

struct EditActivityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AuthStore.self) private var auth
    let activity: ActivityView
    let onSaved: (ActivityView) -> Void

    @State private var input: UpdateActivityInput
    @State private var cover: ActivityCoverDraft
    @State private var original: ActivityView
    @State private var liveCounts: ActivityView
    @State private var limitCapacity: Bool
    @State private var capacityText: String
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var owner: TeamViewer?
    @State private var verified: ActivityWatch?
    @State private var check: UUID?
    @State private var problem: String?
    private var watch: ActivityWatch { ActivityWatch(viewer: TeamViewer(auth), phase: phase, slot: String(activity.id)) }
    private var ready: Bool { verified == watch && phase == .active && auth.isAuthenticated && activity.canEdit }

    init(activity: ActivityView, onSaved: @escaping (ActivityView) -> Void) {
        self.activity = activity
        self.onSaved = onSaved
        _cover = State(initialValue: ActivityCoverDraft(original: activity.coverUrl))
        _original = State(initialValue: activity)
        _liveCounts = State(initialValue: activity)
        _input = State(initialValue: UpdateActivityInput(activity: activity))
        _limitCapacity = State(initialValue: activity.capacity != nil)
        _capacityText = State(initialValue: activity.capacity.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                ActivityCoverPicker(draft: cover, category: original.category)
                Section("基本信息") {
                    TextField("活动标题", text: $input.title, axis: .vertical)
                        .font(.title3.weight(.semibold)).lineLimit(1...3)
                    TextField("详细地点", text: $input.location, axis: .vertical).lineLimit(1...3)
                    LabeledContent("主办方", value: original.organizerName)
                }
                ActivityDateFields(start: $input.startsAt, end: $input.endsAt, deadline: $input.signupDeadline)
                Section {
                    Toggle("限制名额", isOn: $limitCapacity)
                    if limitCapacity { TextField("1 至 10000 人", text: $capacityText).keyboardType(.numberPad) }
                } header: {
                    Text("名额")
                } footer: {
                    Text("已报名 \(liveCounts.registeredCount) 人，候补 \(liveCounts.waitlistCount) 人。名额不得低于已报名人数，扩容后候补按顺序转正。")
                }
                Section("介绍与须知") {
                    TextField("活动介绍", text: $input.description, axis: .vertical).lineLimit(4...10)
                    TextField("报名须知", text: $input.notice, axis: .vertical).lineLimit(2...6)
                }
                if let invalidReason { Section { Text(invalidReason).foregroundStyle(UniColor.danger) } }
                else { ActivityChangePreview(impact: impact) }
                if let errorMessage { Section { Text(errorMessage).foregroundStyle(UniColor.danger) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(UniColor.paper)
            .tint(UniColor.link)
            .disabled(!ready || isSaving)
            .accessibilityHidden(!ready)
            .overlay {
                if !ready {
                    ActivityRecheck(problem: phase == .active ? problem : nil) { Task { await recheck() } }
                }
            }
            .environment(\.timeZone, ActivityTime.zone)
            .navigationTitle("编辑活动")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarLeading) {
                    if cover.uploading { Button("取消上传") { cover.cancelUpload() } }
                    else { Button("取消") { dismiss() }.disabled(isSaving) }
                }
                UniTopItem(placement: .topBarTrailing) {
                    if isSaving { UniBusy() } else { Button("保存") { Task { await save() } }.disabled(!canSave) }
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .task(id: watch) {
            verified = nil
            check = nil
            if phase != .active || owner != watch.viewer { cover.cancelUpload() }
            if let owner, owner != watch.viewer { dismiss(); return }
            owner = watch.viewer
            guard phase == .active else { return }
            await recheck()
            while !Task.isCancelled, problem == nil {
                do { try await Task.sleep(for: .seconds(activity.refreshInterval())) } catch { return }
                if !isSaving, check == nil { await recheck() }
            }
        }
    }

    private var draft: UpdateActivityInput {
        var value = input
        value.capacity = limitCapacity ? Int(capacityText) : nil
        value.coverUrl = cover.removing ? "" : nil
        return value
    }

    private var impact: ActivityEditImpact {
        ActivityEditImpact(from: liveCounts, to: draft, replacingCover: cover.jpeg != nil)
    }

    private var invalidReason: String? {
        let count = Int(capacityText) ?? 0
        if limitCapacity, !(1...10000).contains(count) || count < liveCounts.registeredCount {
            return "请输入不低于已报名人数的名额，上限 10000 人。"
        }
        if [input.title, input.location, input.description].contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return "请填写标题、地点和活动介绍。"
        }
        if input.startsAt <= Date() || input.endsAt <= input.startsAt || input.signupDeadline > input.startsAt {
            return "请检查活动时间与报名截止时间。"
        }
        return ActivityTextLimits.problem(title: input.title, location: input.location, description: input.description,
                                          notice: input.notice)
    }

    private var canSave: Bool {
        ready && !isSaving && !cover.preparing && !cover.uploading && invalidReason == nil && !impact.changes.isEmpty
    }

    @MainActor private func recheck() async {
        let snapshot = watch
        guard phase == .active, auth.isAuthenticated, owner == snapshot.viewer else { return }
        let token = UUID()
        check = token
        problem = nil
        defer { if check == token { check = nil } }
        do {
            let live = try await APIClient.shared.activity(id: activity.id)
            guard check == token, snapshot == watch, !Task.isCancelled else { return }
            guard live.id == activity.id, live.canEdit, live.teamId == activity.teamId else {
                verified = nil
                problem = "当前已不能编辑本场活动。"
                return
            }
            guard input.version == live.version, original.coverUrl == live.coverUrl,
                  ActivityEditImpact(from: original, to: UpdateActivityInput(activity: live)).changes.isEmpty else {
                verified = nil
                problem = "活动内容已被更新，请先返回查看最新内容再编辑。"
                return
            }
            liveCounts = live
            verified = snapshot
        } catch {
            guard check == token, snapshot == watch, !Task.isCancelled else { return }
            verified = nil
            problem = error.localizedDescription
        }
    }

    @MainActor private func save() async {
        guard canSave else { return }
        let viewer = watch.viewer
        var request = draft
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            request.coverUrl = try await cover.resolve()
            guard !Task.isCancelled, viewer == watch.viewer, owner == viewer, ready else { return }
            await recheck()
            guard !Task.isCancelled, viewer == watch.viewer, owner == viewer, ready, invalidReason == nil else { return }
            let updated = try await APIClient.shared.updateActivity(id: activity.id, request)
            guard !Task.isCancelled, viewer == watch.viewer, owner == viewer, updated.id == activity.id else { return }
            onSaved(updated)
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, viewer == watch.viewer, owner == viewer else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "保存失败，请重试"
            if teamNeedsReview(error) { verified = nil; await recheck() }
        }
    }
}

// MARK: - 通知

struct NotificationsView: View {
    let badge: Int?
    var onPageChange: (Bool) -> Void = { _ in }
    @State private var loadedFor: String?
    @State private var loadedBadge: Int?
    private var scope: String { "\(auth.authenticationRevision)-\(auth.profile?.id ?? 0)-\(auth.profile?.schoolId ?? 0)-\(onlyUnread)" }
    @Environment(AuthStore.self) private var auth
    @State private var items: [AppNotification] = []
    @State private var next: String?
    @State private var request: UUID?
    @State private var unread = 0
    @State private var onlyUnread = false
    @State private var loaded = false
    @State private var working = false
    @State private var errorMessage: String?
    @State private var route: CampusDestination?
    @State private var notice: AppNotification?
    @State private var teamInvites = false
    @State private var operationError: String?

    private var visibleBadge: Int? {
        route == nil && !teamInvites && notice == nil ? badge : nil
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 18) {
                Button("全部") { onlyUnread = false }
                    .foregroundStyle(!onlyUnread ? UniColor.blue : UniColor.secondary)
                Button("未读 \(unread)") { onlyUnread = true }
                    .foregroundStyle(onlyUnread ? UniColor.blue : UniColor.secondary)
                Spacer()
                Button("全部已读", systemImage: "checkmark.circle") { readAll() }
                    .disabled(working || unread == 0)
            }
            .font(.subheadline.weight(.medium)).buttonStyle(.plain)
            .padding(.horizontal, 18).frame(minHeight: 44)
            List {
                ForEach(items) { item in row(item) }
                Group {
                    if let errorMessage {
                        UniErrorState(errorMessage) { Task { await load(more: next != nil) } }
                    } else if request != nil {
                        UniBusy().frame(maxWidth: .infinity).padding()
                    } else if next != nil {
                        Button("加载更多通知") { Task { await load(more: true) } }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .onAppear { Task { await load(more: true) } }
                    } else if loaded && items.isEmpty {
                        UniEmptyState(icon: "bell", title: onlyUnread ? "没有未读通知" : "还没有通知",
                                      message: "闲置咨询、圈内回复、活动和审核结果都会出现在这里。")
                    }
                }.listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .refreshable { await load() }
        }
        // A count change refreshes just the list. Keep the path and any open
        // destination alive, and keep pagination after our own read receipt.
        .task(id: "\(scope):\(visibleBadge ?? -1)") {
            guard !Task.isCancelled else { return }
            if loadedFor != scope {
                loadedFor = scope
                loadedBadge = nil
                route = nil
                teamInvites = false
                notice = nil
                items = []
                next = nil
                loaded = false
            }
            guard let visibleBadge else { return }
            if loaded, unread == visibleBadge { loadedBadge = visibleBadge }
            else if !loaded || loadedBadge != visibleBadge { await load() }
        }
        .onChange(of: route != nil || teamInvites || notice != nil, initial: true) { _, open in
            onPageChange(open)
        }
        .campusPage($route)
        .uniNavigationDestination(isPresented: $teamInvites) {
            StudentTeamsView(changed:{}).environment(auth).toolbar(.visible, for: .navigationBar)
        }
        .uniNavigationDestination(item: $notice) { note in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(note.title).font(.title2.bold())
                    Text(MessageTimeline.label(note.createdAt)).font(.caption).foregroundStyle(.secondary)
                    Text(note.body).textSelection(.enabled).lineSpacing(4)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .navigationTitle("通知详情").navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
        }
        .uniAlert("通知提示", isPresented: Binding(get: { operationError != nil }, set: { if !$0 { operationError = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(operationError ?? "") }
    }

    private func row(_ item: AppNotification) -> some View {
        let legacy: Bool
        if case .meetings? = item.destination { legacy = true }
        else { legacy = item.type == "MARKET_MEET" }
        return Button { open(item) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon(item.type))
                    .font(.body.weight(.semibold)).foregroundStyle(tint(item.type))
                    .frame(width: 40, height: 40)
                    .background(tint(item.type).opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(legacy ? "闲置状态更新" : item.title).font(.headline).foregroundStyle(.primary)
                        if !item.read { Circle().fill(UniColor.danger).frame(width: 7, height: 7) }
                        Spacer()
                        Text(RelativeTime.text(from: item.createdAt)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(legacy ? "打开物品，查看当前状态。" : item.body).font(.subheadline).foregroundStyle(.secondary)
                }
            }.multilineTextAlignment(.leading).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(item.read ? "查看通知" : "查看并标为已读")
            .listRowBackground(Color.clear)
    }

    private func open(_ item: AppNotification) {
        if !item.read {
            let viewer = TeamViewer(auth)
            Task {
                guard viewer == TeamViewer(auth) else { return }
                do {
                    let count = try await APIClient.shared.readNotification(id: item.id)
                    guard viewer == TeamViewer(auth) else { return }
                    unread = min(count, max(0, unread - 1))
                    if onlyUnread { items.removeAll { $0.id == item.id } }
                    else if let index = items.firstIndex(where: { $0.id == item.id }) { items[index].read = true }
                    NotificationCenter.default.post(name: .unipoNotificationsRead, object: nil)
                } catch {
                    if viewer == TeamViewer(auth) { operationError = "未能标记已读，请稍后重试" }
                }
            }
        }
        if let target = item.destination { route = .link(target) }
        else if let id = item.bulletinId { route = .link(.bulletin(id)) }
        else if let id = item.postId { route = .link(.post(id)) }
        else if let id = item.activityId { route = .link(.activity(id)) }
        else {
            switch item.type {
            case "CIRCLE_REPLY": route = .myCircles
            case "COMMUNITY_FLAG": route = .review
            case "REPORT_RESOLVED": route = .reports
            case "TEAM_INVITE","TEAM_POSITION": teamInvites = true
            case "IDENTITY_DECISION", "APPEAL_RESULT", "CONTENT_REMOVED": route = .applications
            case "PATHWAY_REMINDER", "PATHWAY_RESOLVED": route = .growth
            case "MARKET_MEET", "MARKET": route = .marketInquiries
            default: notice = item
            }
        }
    }

    private func readAll() {
        guard !working else { return }
        working = true
        let viewer = TeamViewer(auth)
        Task {
            defer { working = false }
            guard viewer == TeamViewer(auth) else { return }
            do {
                _ = try await APIClient.shared.readAllNotifications()
                guard viewer == TeamViewer(auth) else { return }
                NotificationCenter.default.post(name: .unipoNotificationsRead, object: nil)
                await load()
            } catch {
                if viewer == TeamViewer(auth) { operationError = error.localizedDescription }
            }
        }
    }

    private func load(more: Bool = false) async {
        if more && (request != nil || next == nil) { return }
        guard auth.isAuthenticated, !Task.isCancelled else { return }
        let version = UUID(), viewer = TeamViewer(auth)
        let requestedBadge = badge
        let cursor = more ? next : nil
        let unreadFilter = onlyUnread
        request = version
        errorMessage = nil
        if !more { next = nil }
        defer { if request == version { request = nil } }
        do {
            let result = try await APIClient.shared.notifications(cursor: cursor, onlyUnread: unreadFilter)
            guard request == version, viewer == TeamViewer(auth),
                  unreadFilter == onlyUnread, !Task.isCancelled else { return }
            if result.hasMore && (result.nextCursor == nil || result.nextCursor == cursor) {
                throw URLError(.cannotParseResponse)
            }
            var ids = Set<Int64>()
            items = ((more ? items : []) + result.items).filter { ids.insert($0.id).inserted }
            unread = result.unreadCount
            next = result.hasMore ? result.nextCursor : nil
            if !more { loadedBadge = requestedBadge }
            loaded = true
        } catch {
            if request == version && viewer == TeamViewer(auth) && !Task.isCancelled {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? "通知加载失败"
            }
        }
    }

    private func icon(_ type: String) -> String {
        switch type {
        case "REGISTRATION_APPROVED", "WAITLIST_PROMOTED": return "checkmark.circle.fill"
        case "TEAM_INVITE","TEAM_POSITION","TEAM_APPOINTMENT": return "person.2.fill"
        case "REGISTRATION_REJECTED", "REGISTRATION_DISQUALIFIED", "CHECKIN_REVOKED": return "exclamationmark.circle.fill"
        case "ACTIVITY_CANCELLED": return "xmark.circle.fill"
        case "ACTIVITY_CHANGED": return "calendar.badge.exclamationmark"
        case "MARKET", "MARKET_MEET": return "bag.fill"
        case "CIRCLE_REPLY", "CIRCLE_MEMBER": return "number"
        case "COMMUNITY_FLAG": return "checkmark.shield.fill"
        case "PATHWAY_RESOLVED", "PATHWAY_REMINDER": return "graduationcap.fill"
        case "FOLLOWING_POST": return "square.text.square.fill"
        case "REPORT_RESOLVED": return "checkmark.shield.fill"
        case "CONTENT_REMOVED": return "exclamationmark.triangle.fill"
        case "POST_APPROVED": return "checkmark.seal.fill"
        default: return "bell.fill"
        }
    }

    private func tint(_ type: String) -> Color {
        switch type {
        case "REGISTRATION_REJECTED", "CHECKIN_REVOKED", "ACTIVITY_CANCELLED", "CONTENT_REMOVED": return UniColor.danger
        case "MARKET", "MARKET_MEET": return ExchangeColor.coral
        case "CIRCLE_REPLY", "CIRCLE_MEMBER": return ExchangeColor.purple
        case "PATHWAY_RESOLVED", "PATHWAY_REMINDER": return ExchangeColor.green
        case "ACTIVITY_CHANGED": return UniColor.gold
        default: return UniColor.blue
        }
    }
}

struct ActivityRef: Identifiable {
    let id: Int64
}

extension Notification.Name {
    /// 通知页打开并标记已读后，底栏角标立即刷新。
    static let unipoNotificationsRead = Notification.Name("unipo.notifications.read")
}
