import SwiftUI
import UniPOCore
import UniPOUI

struct ActivityListTab: Identifiable, Hashable {
    let id: String
}

/// 发布范围和奖励由服务端按所选组织、任期或个人权限核定。
struct CreateActivityView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let profile: ActivityOrganizerProfile
    var team: StudentDuty? = nil
    var requestedDraft: UUID? = nil
    @State private var selectedTeam: StudentDuty?
    @State private var owner: TeamViewer?
    @State private var verified: ActivityWatch?
    @State private var authority: ActivityOrganizerProfile?
    @State private var check: UUID?
    @State private var problem: String?
    private var permission: ActivityOrganizerProfile { authority ?? profile }
    private var watch: ActivityWatch { ActivityWatch(viewer: TeamViewer(auth), phase: phase, slot: String(team?.id ?? 0)) }
    private var ready: Bool {
        phase == .active && watch == verified && owner == watch.viewer &&
        auth.isAuthenticated && permission.canPublish && notebook?.permit.valid() == true &&
        (selectedTeam?.allows(.publish) ?? true)
    }
    var onPublished: (() -> Void)? = nil

    @State private var input = CreateActivityInput()
    @State private var cover = ActivityCoverDraft()
    @State private var limitCapacity = true
    @State private var capacityText = "50"
    @State private var colleges: [CollegeOption] = []
    @State private var majors: [MajorOption] = []
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var published: ActivityView?
    @State private var notebook: ActivityDraftSession?
    @State private var blank: ActivityDraft?
    @State private var restored = false
    @State private var leave = false
    @State private var closing = false
    @State private var draftIssue: String?
    @State private var pendingSave: Task<Void,Never>?
    @State private var saveTicket = UUID()
    @State private var present = true

    private var snapshot: ActivityDraft? {
        guard let notebook else { return nil }
        return ActivityDraft(permit:notebook.permit,input:input,limitCapacity:limitCapacity,
                             capacityText:capacityText,jpeg:cover.jpeg,
                             media:cover.uploaded.flatMap { ActivityDraft.Media(path:$0) })
    }

    private var hasDraft: Bool { notebook?.current != nil || snapshot != blank }

    private let categories = ActivityCategory.allCases.map { ($0.rawValue,$0.label) }

    private var collegeChoices: [(Int64?, String)] {
        [(nil, "请选择")] + allowedColleges.map { (Optional($0.id), $0.name) }
    }

    private var majorChoices: [(Int64?, String)] {
        [(nil, "请选择")] + allowedMajors.map { (Optional($0.id), $0.name) }
    }

    private var yearChoices: [(Int?, String)] {
        var choices: [(Int?, String)] = [(nil, "不限")]
        let years = entryYears
        if let previous = input.audienceEntryYear, !years.contains(previous) {
            choices.append((previous, "\(previous) 级 · 请重新选择"))
        }
        choices += years.map { (Optional($0), "\($0) 级") }
        return choices
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                draftStatus
                ActivityCoverPicker(draft:cover,category:input.category,displayPermitted:ready)
                Section("基本信息") {
                    TextField("活动标题", text: $input.title, axis: .vertical)
                        .font(.title3.weight(.semibold)).lineLimit(1...3)
                    UniSelectionField("类型", selection: $input.category, categories, inline: true)
                    if let selectedTeam {
                        LabeledContent("学生组织",value:selectedTeam.name)
                    } else {
                        TextField("主办方（默认用你的名字）", text: $input.organizerName)
                    }
                    TextField("详细地点", text: $input.location, axis: .vertical).lineLimit(1...3)
                }
                ActivityDateFields(start: $input.startsAt, end: $input.endsAt, deadline: $input.signupDeadline, creating: true)
                Section {
                    UniChoiceBar("面向", selection: Binding(get: { input.audienceScope }, set: selectScope),
                                 values: permission.allowedScopes, label: scopeTitle)
                    if input.audienceScope == "COLLEGE" {
                        UniSelectionField("学院", selection: $input.audienceCollegeId, collegeChoices,
                                          isEnabled: { _ in ready && input.audienceScope == "COLLEGE" })
                    }
                    if input.audienceScope == "MAJOR" {
                        UniSelectionField("专业", selection: $input.audienceMajorId, majorChoices,
                                          isEnabled: { _ in ready && input.audienceScope == "MAJOR" })
                    }
                    UniSelectionField("年级", selection: $input.audienceEntryYear, yearChoices, inline: true)
                } header: {
                    Text("报名范围")
                } footer: {
                    Text("本校所有同学都能看到这个活动，只有范围内的同学可以报名。")
                }
                Section {
                    Toggle("限制名额", isOn: $limitCapacity)
                    if limitCapacity {
                        TextField("1 至 10000 人", text: $capacityText).keyboardType(.numberPad)
                        Toggle("满员后允许候补", isOn: $input.waitlistEnabled)
                    }
                    Toggle("报名需要审核", isOn: $input.requireApproval)
                } header: {
                    Text("名额与审核")
                } footer: {
                    if limitCapacity && !(1...10000).contains(Int(capacityText) ?? 0) {
                        Text("名额应为 1 至 10000 之间的整数。").foregroundStyle(UniColor.danger)
                    } else if input.requireApproval {
                        Text("提交申请不占名额，组织者审核通过后才计入报名或候补。")
                    }
                }
                if selectedTeam == nil && (permission.maxRewardXp > 0 || permission.maxRewardCoins > 0) {
                Section {
                    UniCounter("经验 +\(input.rewardXp)", value: $input.rewardXp, in: 0...permission.maxRewardXp, step: 5)
                    UniCounter("金币 +\(input.rewardCoins)", value: $input.rewardCoins, in: 0...permission.maxRewardCoins, step: 5)
                } header: {
                    Text("签到奖励")
                } footer: {
                    Text("你的身份每场最多可设 \(permission.maxRewardXp) 经验、\(permission.maxRewardCoins) 金币，签到成功后发放。")
                }
                }
                Section("介绍与须知") {
                    TextField("活动介绍", text: $input.description, axis: .vertical).lineLimit(4...10)
                    TextField("报名须知（可选）", text: $input.notice, axis: .vertical).lineLimit(2...6)
                }
                if let problem = textProblem {
                    Section { Text(problem).foregroundStyle(UniColor.danger) }
                } else if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(UniColor.danger) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(UniColor.paper)
            .tint(UniColor.link)
            .disabled(isSubmitting || closing || !ready || published != nil)
            .accessibilityHidden(!ready)
            .overlay {
                if !ready, published == nil {
                    ActivityRecheck(problem: phase == .active ? problem : nil) { Task { await prepare() } }
                }
            }
            .navigationTitle("发布活动")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarLeading) {
                    if cover.uploading { Button("取消上传") { cover.cancelUpload() } }
                    else {
                        UniBarButton(.close) {
                            if ready && hasDraft { leave = true } else { dismiss() }
                        }.disabled(isSubmitting || closing)
                    }
                }
                UniTopItem(placement: .topBarTrailing) {
                    if isSubmitting { UniBusy() } else {
                        Button("发布") { Task { await submit() } }.disabled(!canSubmit)
                    }
                }
            }
            .environment(\.timeZone,ActivityTime.zone)
            .uniConfirmationDialog("要保留这份活动草稿吗？",isPresented:$leave,titleVisibility:.visible) {
                Button("保存草稿并退出") { Task { await close(discard:false) } }
                Button("丢弃草稿",role:.destructive) { Task { await close(discard:true) } }
                if draftIssue != nil {
                    Button("放弃当前输入，保留原稿",role:.destructive) {
                        cancelDeferredSave()
                        closing = true
                        dismiss()
                    }
                }
                Button("继续编辑",role:.cancel) {}
            } message: {
                Text("仅保存在这台设备。重新发布活动时可以继续编辑。")
            }
            .uniAlert("活动已发布", isPresented: Binding(get: { published != nil }, set: { if !$0 { dismiss() } })) {
                Button("好的") { dismiss() }
            } message: {
                Text("本校同学现在可以在「校园活动」里看到并报名。")
            }
        }
        .interactiveDismissDisabled(isSubmitting || closing || (ready && hasDraft))
        .onChange(of:snapshot) { old,next in
            guard old != nil, let next, ready, !isSubmitting, !closing, published == nil else { return }
            planSave(next)
        }
        .onChange(of:phase) { _,value in
            if value != .active {
                leave = false
                if hasDraft, let snapshot, !isSubmitting, !closing, published == nil, problem == nil {
                    planSave(snapshot,immediate:true)
                }
            }
        }
        .onAppear { present = true }
        .onDisappear {
            if isSubmitting || closing { present = false }
        }
        .task(id: watch) {
            check = nil
            verified = nil
            if phase != .active || owner != watch.viewer { cover.cancelUpload() }
            if let owner, owner != watch.viewer { dismiss(); return }
            owner = watch.viewer
            guard phase == .active, published == nil else { return }
            await prepare()
            while !Task.isCancelled, published == nil {
                let expiry = ActivityTime.parse(selectedTeam?.expiresAt)?.timeIntervalSinceNow
                do { try await Task.sleep(for:.seconds(max(0.1,min(30,expiry ?? 30)))) } catch { return }
                if selectedTeam?.allows(.publish) == false {
                    verified = nil
                    cover.cancelUpload()
                    leave = false
                    problem = "任期已结束，活动草稿已隐藏。"
                    return
                }
                if !isSubmitting, !closing, check == nil, problem == nil { await prepare() }
            }
        }
    }

    private var draftStatus: some View {
        Section {
            if !hasDraft {
                Label(selectedTeam == nil ? "个人活动 · 草稿仅保存在本机" : "组织活动 · 草稿仅本届任期可见",
                      systemImage:selectedTeam == nil ? "person" : "person.2")
                    .foregroundStyle(.secondary)
            } else if let draftIssue {
                Button { if let snapshot { planSave(snapshot,immediate:true) } } label: {
                    Label(draftIssue,systemImage:"exclamationmark.circle").foregroundStyle(UniColor.danger)
                }
            } else {
                let saved = notebook?.current?.copy == snapshot
                Label(saved ? (restored ? "已恢复本机草稿" : "草稿已保存在本机") : "正在保存草稿",
                      systemImage:saved ? "checkmark.circle" : "doc.text")
                    .foregroundStyle(.secondary)
            }
            if input.startsAt <= Date() || input.signupDeadline <= Date() {
                Label("请更新活动时间和报名截止时间",systemImage:"clock.badge.exclamationmark")
                    .foregroundStyle(UniColor.danger)
            }
        }.font(.footnote)
    }

    private func selectScope(_ value: String) {
        guard value != input.audienceScope else { return }
        input.audienceScope = value
        input.audienceCollegeId = value == "COLLEGE" && permission.level == "COLLEGE" ? permission.collegeId : nil
        input.audienceMajorId = value == "MAJOR" && permission.level == "MAJOR" ? permission.majorId : nil
    }

    private var entryYears: [Int] {
        let year = ActivityTime.calendar.component(.year, from: Date())
        return Array((year - 4)...year).reversed()
    }

    private var allowedColleges: [CollegeOption] {
        permission.level == "COLLEGE" ? colleges.filter { $0.id == permission.collegeId } : colleges
    }

    private var allowedMajors: [MajorOption] {
        switch permission.level {
        case "MAJOR": return majors.filter { $0.id == permission.majorId }
        case "COLLEGE": return majors.filter { $0.collegeId == permission.collegeId }
        default: return majors
        }
    }

    private var canSubmit: Bool {
        ready && !isSubmitting && !closing && published == nil && permission.allowedScopes.contains(input.audienceScope)
            && notebook != nil && (input.audienceEntryYear.map(entryYears.contains) ?? true)
            && !cover.preparing && !cover.uploading && textProblem == nil
            && input.startsAt > Date() && input.endsAt > input.startsAt
            && input.signupDeadline > Date() && input.signupDeadline <= input.startsAt
            && !input.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !input.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !input.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!limitCapacity || (1...10000).contains(Int(capacityText) ?? 0))
            && (input.audienceScope != "COLLEGE" || allowedColleges.contains { $0.id == input.audienceCollegeId })
            && (input.audienceScope != "MAJOR" || allowedMajors.contains { $0.id == input.audienceMajorId })
    }

    private var textProblem: String? {
        ActivityTextLimits.problem(title: input.title, location: input.location, description: input.description,
                                   notice: input.notice, organizer: input.organizerName)
    }

    private func scopeTitle(_ scope: String) -> String {
        switch scope {
        case "COLLEGE": return "学院"
        case "MAJOR": return "专业"
        default: return "全校"
        }
    }

    @MainActor private func prepare() async {
        let snapshot = watch
        guard phase == .active, auth.isAuthenticated, owner == snapshot.viewer,
              let user = snapshot.viewer.user, let school = snapshot.viewer.school else {
            problem = "请先登录并确认所在学校。"
            return
        }
        let token = UUID()
        check = token
        problem = nil
        defer { if check == token { check = nil } }
        do {
            let place = PrivateNotebook.Space(owner:user,school:school)
            let locked = selectedTeam ?? team
            let candidates = try await APIClient.shared.activityDraftPermits(space:place,
                candidates:[locked?.id ?? 0],expectedRevision:snapshot.viewer.revision)
            guard check == token, watch == snapshot, !Task.isCancelled else { return }
            guard let permit = candidates.first, permit.valid(),
                  let firstScope = permit.profile.allowedScopes.first,
                  locked?.id == permit.team?.id, locked?.role == permit.team?.role,
                  locked?.scopeType == permit.team?.scopeType, locked?.scopeId == permit.team?.scopeId,
                  locked?.schoolId == permit.team?.schoolId,
                  (authority == nil || authority == permit.profile),
                  (notebook == nil || (notebook?.permit.slot == permit.slot &&
                                       notebook?.permit.team?.expiresAt == permit.team?.expiresAt)) else {
                verified = nil
                problem = "发布权限或范围已变化，请返回后重新打开活动发布页。"
                return
            }
            let fresh = permit.profile
            let target = permit.team
            if authority == nil {
                async let schoolColleges = APIClient.shared.collegeOptions(schoolId: school)
                async let schoolMajors = APIClient.shared.majorOptions(schoolId: school, collegeId: nil)
                let options = try await (schoolColleges, schoolMajors)
                let opened = try await ActivityDraftSession(permit:permit,expected:requestedDraft)
                guard check == token, watch == snapshot, !Task.isCancelled, permit.valid() else { return }
                colleges = options.0
                majors = options.1
                input.audienceScope = firstScope
                if firstScope == "COLLEGE" { input.audienceCollegeId = fresh.collegeId }
                if firstScope == "MAJOR" { input.audienceMajorId = fresh.majorId }
                notebook = opened
                blank = self.snapshot
                if let copy = opened.current?.copy {
                    input = copy.input
                    capacityText = copy.capacityText
                    limitCapacity = copy.limitCapacity
                    cover = ActivityCoverDraft(copy:copy)
                    restored = true
                }
            }
            selectedTeam = target
            authority = fresh
            verified = snapshot
        } catch {
            guard check == token, watch == snapshot, !Task.isCancelled else { return }
            verified = nil
            problem = (error as? CocoaError).map(draftProblem) ?? error.localizedDescription
        }
    }

    private func draftProblem(_ error: Error) -> String {
        switch error {
        case CocoaError.fileWriteFileExists: return "草稿已在别处更改。请返回草稿箱，核对最新内容。"
        case CocoaError.fileReadNoPermission, CocoaError.fileWriteNoPermission:
            return "活动发布范围已变化，请重新核对权限。"
        case CocoaError.fileReadCorruptFile: return "本机活动草稿暂时无法读取。"
        default: return "草稿未保存，请检查可用空间后重试。"
        }
    }

    @MainActor private func planSave(_ copy: ActivityDraft, immediate: Bool = false) {
        guard let notebook, let owner, owner == watch.viewer, notebook.permit.accepts(copy) else { return }
        pendingSave?.cancel()
        let ticket = UUID()
        saveTicket = ticket
        restored = false
        pendingSave = Task {
            do {
                if !immediate { try await Task.sleep(for:.milliseconds(550)) }
                guard !Task.isCancelled, ticket == saveTicket, !closing, !isSubmitting, published == nil else { return }
                try await notebook.commit(copy == blank ? nil : copy) {
                    ticket == saveTicket && owner == watch.viewer && problem == nil && published == nil
                }
                if ticket == saveTicket, owner == watch.viewer { draftIssue = nil }
            } catch is CancellationError {
                return
            } catch {
                if ticket == saveTicket, owner == watch.viewer { draftIssue = draftProblem(error) }
            }
        }
    }

    private func cancelDeferredSave() {
        pendingSave?.cancel()
        pendingSave = nil
        saveTicket = UUID()
    }

    @MainActor private func close(discard: Bool) async {
        guard ready, !closing, !isSubmitting, published == nil, let notebook, let snapshot,
              let owner, owner == watch.viewer else { return }
        closing = true
        cancelDeferredSave()
        do {
            try await notebook.commit(discard ? nil : snapshot) {
                owner == watch.viewer && problem == nil && published == nil
            }
            guard present, owner == watch.viewer else { return }
            dismiss()
        } catch {
            guard present, owner == watch.viewer else { return }
            draftIssue = draftProblem(error)
            closing = false
        }
    }

    @MainActor private func submit() async {
        guard canSubmit, let viewer = owner, let school = viewer.school, school > 0,
              let notebook, let original = snapshot else { return }
        var request = input
        request.teamId = selectedTeam?.id
        request.capacity = limitCapacity ? Int(capacityText) : nil
        if !limitCapacity { request.waitlistEnabled = false }
        if request.audienceScope != "COLLEGE" { request.audienceCollegeId = nil }
        if request.audienceScope != "MAJOR" { request.audienceMajorId = nil }
        isSubmitting = true
        cancelDeferredSave()
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            guard let before = try await notebook.commit(original,whileValid:{
                present && viewer == watch.viewer && ready
            }), present, viewer == watch.viewer, ready, !Task.isCancelled else { return }
            draftIssue = nil
            request.coverUrl = try await cover.resolve { bytes in
                let photo = try await APIClient.shared.uploadImage(data:bytes,filename:"activity.jpg",purpose:"activity",
                                                                   expectedRevision:viewer.revision)
                guard let media = ActivityDraft.Media(path:photo.url,matching:photo.id) else {
                    throw ToolIssue("封面上传结果不完整，请重新选择。")
                }
                return media.path
            }
            guard !Task.isCancelled, viewer == watch.viewer, viewer == owner, ready,
                  present, let updated = snapshot else { return }
            let receipt: ActivityDraft.Entry
            if updated != before.copy {
                guard let saved = try await notebook.commit(updated,whileValid:{
                    present && viewer == watch.viewer && ready
                }) else { return }
                receipt = saved
            } else { receipt = before }
            guard !Task.isCancelled, present, viewer == watch.viewer, ready else { return }
            let result = try await APIClient.shared.createActivity(request,expectedSchoolId:school,
                                                                   expectedRevision:viewer.revision)
            guard result.id > 0, result.teamId == receipt.copy.slot.teamId else {
                throw ToolIssue("活动回执不完整，请先到「我发布的」核对。")
            }
            _ = try? await ActivityDraftStore.shared.published(notebook.permit,version:receipt.version)
            guard !Task.isCancelled, present, viewer == watch.viewer, viewer == owner else { return }
            published = result
            onPublished?()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, present, viewer == watch.viewer, viewer == owner else { return }
            if let local = error as? CocoaError { draftIssue = draftProblem(local); return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "发布失败，请检查后重试"
            if case APIError.server("STATE_CONFLICT",_,409) = error { return }
            if teamNeedsReview(error) { verified = nil; await prepare() }
        }
    }
}
