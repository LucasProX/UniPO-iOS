import SwiftUI
import UniPOCore
import UniPOUI

struct PathwayDetailView: View {
    @Environment(AuthStore.self) private var auth
    let book: PathwayBook
    let topicID: String
    let previewYear: Int?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var section: Int
    @State private var proposal: PlanProposal?
    @State private var complete = false

    private struct PlanProposal: Identifiable {
        let id = UUID()
        let step: String?
    }

    init(book: PathwayBook, topicID: String, previewYear: Int? = nil, showSteps: Bool = false) {
        self.book = book
        self.topicID = topicID
        self.previewYear = previewYear
        _section = State(initialValue: showSteps ? 1 : 0)
    }

    @State private var correcting = false
    @State private var undo = false
    @State private var corrected = false
    @State private var original: PostView?
    @State private var storyError: String?

    var body: some View {
        Group {
            if let map = book.map, let topic = map.topics.first(where: { $0.id == topicID }) {
                reading(topic, map: map)
            } else if book.working {
                UniBusy("正在读取指南")
            } else {
                UniFeedback {
                    Label("这篇指南暂不可用", systemImage: "book.closed")
                } description: {
                    Text(book.failure ?? "返回成长地图选择其他主题，或重新读取。")
                } actions: {
                    Button("重新读取") { Task { await book.load() } }.buttonStyle(UniAction())
                }
                .uniFeedbackPage()
            }
        }
        .background(UniColor.paper)
        .navigationTitle("成长指南")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func reading(_ topic: PathwayTopic, map: PathwayMap) -> some View {
        VStack(spacing: 0) {
            GuideSectionPicker(name: "指南栏目", selection: $section, titles: ["怎么看", "行动步骤", "同学经验"])
                .padding(.horizontal, 16).padding(.bottom, 5)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    intro(topic)
                    if let previewYear, previewYear != map.studyYear {
                        Text(pathwayYear(previewYear)+"预览 · 资格和计划仍按本人资料判断")
                            .font(.footnote).foregroundStyle(UniColor.secondary)
                    }
                    if let message = book.failure {
                        UniErrorState(message, retryTitle: "刷新资料") { Task { await book.load() } }
                    }
                    switch section {
                    case 1: steps(topic)
                    case 2: PathwayTimelineSection(book: book, topic: topic)
                    default: overview(topic, map: map)
                    }
                }
                .padding(16).padding(.bottom, 14)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(section)
            .refreshable { await book.load() }
        }
        .fullScreenCover(item: $proposal) { selection in
            PathwayPlanEditor(book: book, topic: topic, suggested: selection.step)
        }
        .fullScreenCover(isPresented: $correcting) { PathwayCorrectionForm(topic: topic) { corrected = true } }
        .postPage($original)
        .uniConfirmationDialog("撤回这条完成记录？", isPresented: $undo, titleVisibility: .visible) {
            Button("移回我的计划") { act(topic, "UNDO") }
            Button("取消", role: .cancel) {}
        }
        .uniConfirmationDialog("这项计划已完成？", isPresented: $complete, titleVisibility: .visible) {
            Button("标为完成") { act(topic, "DONE") }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只记录个人进度。报考资格和结果请以主管单位的通知为准。")
        }
    }

    @ViewBuilder private func overview(_ topic: PathwayTopic, map: PathwayMap) -> some View {
        let specific = topic.needsLocalCheck || topic.rule != nil || topic.watch != nil
        if specific { PathwayNotice(book: book, map: map, topic: topic) }
        GuideTime(rules: [topic.rule].compactMap { $0 }) { now in
            guide(topic, includeReason: previewYear == nil && topic.rule?.usable(at: now) != false)
        }
        if !specific { PathwayNotice(book: book, map: map, topic: topic) }
        Button {
            section = 1
        } label: {
            HStack {
                Label("看行动步骤与计划", systemImage: "list.bullet")
                Spacer(minLength: 5)
                Image(systemName: "chevron.right").font(.caption)
            }.frame(minHeight: 44).font(.subheadline.bold()).foregroundStyle(studyGreen)
                .contentShape(Rectangle())
        }.buttonStyle(TactileButton(scale: 0.985))
        if corrected {
            Label("纠错已送达，处理结果会发到站内通知。", systemImage: "checkmark.circle")
                .font(.footnote).foregroundStyle(UniColor.secondary)
        } else {
            Button { correcting = true } label: {
                Label("发现错误或过期信息？提交纠错", systemImage: "flag").font(.subheadline).frame(minHeight: 44)
            }
        }
        if map.editor || map.majorEditor == true {
            UniNavigationLink { PathwayRuleEditor(book: book, map: map, topic: topic) } label: {
                Label("维护校方原文与适用条件", systemImage: "doc.text.magnifyingglass")
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private func steps(_ item: PathwayTopic) -> some View {
        let hasPlan = item.plan?.state == "PLANNED" || item.plan?.state == "DONE"
        if hasPlan && previewYear == nil { actions(item) }
        if !item.steps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("可以这样开始").font(.headline).accessibilityAddTraits(.isHeader)
                Text("通用步骤 · 保存后才会加入个人计划").font(.footnote).foregroundStyle(UniColor.secondary)
                ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in
                    if index != 0 { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(index + 1)).font(.subheadline.bold()).foregroundStyle(studyGreen)
                            .monospacedDigit()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(step).font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            if item.plan?.state != "DONE" {
                                Button {
                                    proposal = PlanProposal(step: step)
                                } label: {
                                    Text("设为下一步").frame(minHeight: 44)
                                }
                                .font(.subheadline.weight(.semibold)).tint(studyGreen)
                                .accessibilityLabel("把第 \(index + 1) 步设为下一步")
                                .disabled(book.working)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.pathwaySurface()
        }
        if !hasPlan || previewYear != nil { actions(item) }
        UniNavigationLink { StudyHome(page: .tracks(item.id)) } label: {
            Label("相关练习", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.subheadline.bold()).frame(minHeight: 44)
        }
    }

    private func intro(_ item: PathwayTopic) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let status = item.guidePriority(preview: previewYear != nil) {
                    UniChip(status, tint: UniColor.link)
                } else {
                    Text(item.groupName).font(.footnote).foregroundStyle(UniColor.secondary)
                }
                Spacer()
                let saved = item.plan?.favorite == true
                Button { act(item, saved ? "UNSAVE" : "SAVE") } label: {
                    Label(saved ? "已收藏" : "收藏", systemImage: saved ? "bookmark.fill" : "bookmark")
                        .uniFont(14, weight: .semibold).frame(minHeight: 44)
                }.disabled(book.working)
            }
            Text(item.title).font(.title2.bold()).foregroundStyle(UniColor.ink)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        }
    }

    private func actions(_ topic: PathwayTopic) -> some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                         : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 10) {
            if topic.plan?.state == "PLANNED" {
                Label("我的下一步", systemImage: "calendar").font(.headline).foregroundStyle(studyGreen)
            }
            if topic.plan?.sourceChanged == true {
                Label("参考资料已更新或失效，请重新核对。原记录会保留。", systemImage: "arrow.clockwise")
                    .uniFont(14).foregroundStyle(UniColor.secondary)
            }
            if let note = topic.plan?.stepNote { Text(note).uniFont(16, weight: .medium) }
            if let at = topic.plan?.remindAt {
                Label((topic.plan?.remindedAt == nil ? "站内提醒 " : "已提醒 ") + ActivityTime.short(at),
                      systemImage: "bell").uniFont(14)
                if let reminder = CampusAppointment.plan(topic)?.reminder {
                    DiaryAlertButton(reminder:reminder)
                }
            }
            if let alert = topic.plan?.sourceAlert {
                Label(alert,systemImage:"arrow.clockwise").font(.footnote).foregroundStyle(UniColor.secondary)
            }
            if let postID = topic.plan?.storyId {
                Button(topic.plan?.storyTitle ?? "查看原帖") {
                    Task {
                        storyError = nil
                        do { original = try await APIClient.shared.post(id: postID) }
                        catch { storyError = error.localizedDescription }
                    }
                }
                if let storyError { Text(storyError).uniFont(13).foregroundStyle(UniColor.secondary) }
            }
            if topic.plan?.state == "DONE" {
                Label("完成于 \(topic.plan?.completedAt?.prefix(10) ?? "")", systemImage: "checkmark.circle.fill")
                Button("撤回完成") { undo = true }.buttonStyle(UniGhostButtonStyle())
            } else {
                let planned = topic.plan?.state == "PLANNED"
                Button(planned ? "调整计划与提醒" : "加入我的计划") { proposal = PlanProposal(step: nil) }
                    .buttonStyle(UniPrimaryButtonStyle())
                layout {
                    if planned {
                        Button("我已完成") { complete = true }.buttonStyle(UniGhostButtonStyle())
                        Button("移出计划") { act(topic, "CLEAR") }.buttonStyle(UniGhostButtonStyle())
                    } else if topic.plan?.state == "SKIPPED" {
                        Button("恢复到地图") { act(topic, "CLEAR") }.buttonStyle(UniGhostButtonStyle())
                    } else {
                        Button("暂不适用") { act(topic, "SKIP") }.buttonStyle(UniGhostButtonStyle())
                    }
                }
            }
        }
        .disabled(book.working)
        .pathwaySurface()
    }

    private func guide(_ item: PathwayTopic, includeReason: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("通用建议", systemImage: "book").font(.subheadline.bold()).foregroundStyle(studyGreen)
                .accessibilityAddTraits(.isHeader)
            Text(item.value).font(.body).textSelection(.enabled)
            if let raw = item.sourceUrl, let url = BulletinDraft.source(raw) {
                Link(destination: url) {
                    Label("参考 · " + item.reference, systemImage: "arrow.up.right.square")
                        .font(.footnote.weight(.medium)).multilineTextAlignment(.leading).frame(minHeight: 44)
                }
            } else if !item.reference.isEmpty {
                Text("参考 · " + item.reference).font(.footnote).foregroundStyle(UniColor.secondary)
            }
            if includeReason, item.reason != item.rule?.excerpt {
                paragraph("为什么推荐给你", item.reason, value: item.value)
            }
            paragraph("适合谁", item.audience, value: item.value)
            paragraph("什么时候开始", item.timing, value: item.value)
            paragraph("成本和其他选择", item.tradeoff, value: item.value)
            Divider()
            UniNavigationLink { StudyHome(page: .compare(item.id)) } label: {
                Label("和另一个选择比一比", systemImage: "scalemass").font(.subheadline.bold())
                    .frame(minHeight: 44)
            }
        }.pathwaySurface()
    }

    @ViewBuilder private func paragraph(_ header: String, _ text: String, value: String) -> some View {
        if !text.isEmpty, text != value {
            Divider()
            DisclosureGroup {
                Text(text).font(.body).foregroundStyle(UniColor.inkSoft)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(header).font(.headline).foregroundStyle(UniColor.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.tint(UniColor.secondary)
        }
    }

    private func act(_ item: PathwayTopic, _ action: String) {
        let file = AgendaReminderFile(auth)
        let revision = auth.authenticationRevision
        Task {
            guard revision == auth.authenticationRevision, file == AgendaReminderFile(auth) else { return }
            let saved = await book.update { try await APIClient.shared.updatePathway(item, action:action) }
            guard saved, revision == auth.authenticationRevision, let file, file == AgendaReminderFile(auth),
                  let result = book.map?.topics.first(where:{ $0.id == item.id }),
                  let target = AgendaReminders.Target(.guide(item.id)) else { return }
            do {
                let current = CampusAppointment.plan(result)
                try file.save {
                    $0.reconcile(target,date:current?.block.start,active:current != nil,
                                 forget:action == "CLEAR" || action == "SKIP")
                }
            } catch { book.failure = "计划已更新，本机提醒未同步。\(error.localizedDescription)" }
        }
    }
}

struct PathwayPlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    let book: PathwayBook
    @State private var topic: PathwayTopic
    let adopting: PathwayStory?
    @State private var note: String
    @State private var enabled: Bool
    @State private var reminder: Date
    @State private var keepStory = true
    @State private var reviewed = false
    @State private var stored: AgendaReminders.Slot?
    @State private var lead: Int?
    @State private var requesting = false
    @State private var saving = false
    @State private var visible = false
    @State private var ready = false
    @State private var file: AgendaReminderFile?
    @State private var issue: String?
    @State private var savedOnServer = false
    @State private var checkedPost: PostView?
    private var target: AgendaReminders.Target? { AgendaReminders.Target(.guide(topic.id)) }
    private var valid:Bool {
        !saving && !book.working && !requesting && !mustReview && !savedOnServer &&
        !note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && note.utf16.count <= 240 &&
        (!enabled || (AgendaTiming.validPlan(reminder) && AgendaTiming.valid(at:reminder,lead:lead)))
    }
    private var mustReview: Bool {
        adopting == nil && keepStory && topic.plan?.storyId != nil && topic.plan?.sourceAlert != nil &&
        (!reviewed || topic.plan?.storyState == "UNAVAILABLE")
    }

    init(book: PathwayBook, topic: PathwayTopic, adopting: PathwayStory? = nil, suggested: String? = nil) {
        self.book = book
        _topic = State(initialValue:topic)
        self.adopting = adopting
        _note = State(initialValue: suggested ?? topic.plan?.stepNote ?? topic.steps.first ?? "")
        let date = ActivityTime.parse(topic.plan?.remindAt)
        _enabled = State(initialValue: date != nil)
        _reminder = State(initialValue: date ?? Date().addingTimeInterval(86400))
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section(topic.title) {
                    TextField("下一步要做什么", text: $note, axis: .vertical).lineLimit(2...8)
                    if let adopting {
                        Text("参考经验 · " + adopting.post.title).uniFont(14)
                        Text("可点选一段替换上方草稿，再改写为自己的行动。保存后会替换原有的经验引用。").uniFont(13)
                        DisclosureGroup("选取原帖中的一步") {
                            let excerpts = PathwayStory.excerpts(adopting.post.content)
                            ForEach(excerpts.indices, id: \.self) { index in
                                Button {
                                    note = excerpts[index]
                                } label: {
                                    Text(excerpts[index]).multilineTextAlignment(.leading).frame(minHeight: 44)
                                }
                            }
                        }
                        Toggle("引用这篇经验", isOn:$keepStory)
                    } else {
                        if let alert = topic.plan?.sourceAlert {
                            Label(alert,systemImage:"arrow.clockwise").font(.footnote).foregroundStyle(UniColor.secondary)
                        }
                        if topic.plan?.storyId != nil {
                            Toggle(topic.plan?.storyTitle ?? "保留原有经验引用", isOn:$keepStory)
                            if keepStory && topic.plan?.sourceAlert != nil {
                                if topic.plan?.storyState == "UNAVAILABLE" {
                                    Text("原帖已不可见，请关闭上面的引用开关。").font(.footnote).foregroundStyle(UniColor.secondary)
                                } else {
                                    Button("查看最新内容") { Task { await checkPost() } }
                                    Toggle("已核对最新内容", isOn:$reviewed)
                                    if mustReview {
                                        Text("保存前请核对最新内容，或移除这条引用。").font(.footnote).foregroundStyle(UniColor.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if note.utf16.count > 240 { Text("请把下一步缩短到 240 字以内。").foregroundStyle(UniColor.danger) }
                Section {
                    Toggle("安排时间并接收站内提醒", isOn: $enabled)
                    if enabled {
                        UniDateField("计划时间",selection:$reminder).environment(\.timeZone,StudyClock.calendar.timeZone)
                        if !AgendaTiming.validPlan(reminder) {
                            Text("计划时间须在未来五年内").font(.footnote).foregroundStyle(UniColor.danger)
                        }
                        if ready && file != nil {
                            AgendaAlertPicker(lead:$lead,requesting:$requesting,date:reminder)
                        }
                    }
                } footer: {
                    Text("按北京时间安排。站内消息按计划时间发送，本机可另选提前量。关闭时间后会同时移出日历并停止本机提醒。")
                }
                if let issue { Text(issue).foregroundStyle(UniColor.danger) }
                if let message = book.failure { Text(message).foregroundStyle(UniColor.danger) }
            }
            .disabled(saving || savedOnServer)
            .navigationTitle("安排下一步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { Button(savedOnServer ? "完成" : "取消") { dismiss() }.disabled(saving) }
                UniTopItem(placement: .confirmationAction) {
                    Button("保存") { Task { await submit() } }.disabled(!valid || !ready)
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .onAppear {
            visible = true
            guard !ready else { return }
            file = AgendaReminderFile(auth)
            do {
                if let target, let file {
                    stored = try file.load()[target]
                    lead = stored?.lead
                }
                ready = true
            } catch { issue = error.localizedDescription }
        }
        .onDisappear { visible = false }
        .onChange(of:auth.authenticationRevision) { _,_ in dismiss() }
        .onChange(of:auth.profile?.schoolId) { _,_ in dismiss() }
        .fullScreenCover(item:$checkedPost) { post in PostDetailView(post:post) }
    }

    private func checkPost() async {
        guard let id = topic.plan?.storyId, visible else { return }
        let revision = auth.authenticationRevision
        do {
            let post = try await APIClient.shared.post(id:id)
            if post.id == id, visible, revision == auth.authenticationRevision, file == AgendaReminderFile(auth) {
                checkedPost = post
            }
        } catch { if visible { issue = "原帖暂不可读，可以移除引用后保存。" } }
    }

    private func submit() async {
        guard valid, ready, visible, file == AgendaReminderFile(auth), !auth.isSessionRecoveryPending else { return }
        let revision = auth.authenticationRevision
        saving = true
        issue = nil
        defer { saving = false }
        do {
            let due = enabled ? reminder : nil
            let local = enabled ? lead : nil
            if local != nil {
                guard await CourseAlerts.shared.authorize() else { throw ToolIssue("请允许系统通知，或把本机提醒设为不提醒。") }
            }
            guard revision == auth.authenticationRevision, visible, file == AgendaReminderFile(auth) else { return }
            if let due {
                guard AgendaTiming.validPlan(due) else { throw ToolIssue("计划时间须在未来五年内") }
                guard AgendaTiming.valid(at:due,lead:local) else { throw ToolIssue("提醒时间已过，请重新选择。") }
            }
            if let file, let target {
                var check = try file.load()
                try check.applyPlan(target,date:due,selected:local,original:stored)
            }
            let success = await book.update {
                try await APIClient.shared.updatePathway(topic,action:"PLAN",step:note,
                    story:keepStory ? (adopting?.id ?? topic.plan?.storyId) : nil,reminder:due)
            }
            guard success, revision == auth.authenticationRevision, file == AgendaReminderFile(auth) else { return }
            savedOnServer = true
            if let file, let target {
                guard let updated = book.map?.topics.first(where:{ $0.id == topic.id }), updated.plan?.state == "PLANNED" else {
                    throw ToolIssue("未能核对最新计划。")
                }
                let actual = CampusAppointment.plan(updated)?.block.start
                if let due, actual.map({ abs($0.timeIntervalSince(due)) < 1 }) != true { throw ToolIssue("计划时间已变化。") }
                if due == nil && actual != nil { throw ToolIssue("计划仍有安排时间。") }
                try file.save { try $0.applyPlan(target,date:actual,selected:local,original:stored) }
            }
            if visible && !Task.isCancelled { dismiss() }
        } catch {
            issue = savedOnServer ? "计划已保存，本机提醒未同步。\(error.localizedDescription) 请在日历重新核对。"
                                  : error.localizedDescription
        }
    }
}
