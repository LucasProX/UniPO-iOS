import SwiftUI
import UniPOCore
import UniPOUI

extension ToolLibrary {
    /// Only derived time spans are used by the planner. Nothing from the local schedule is uploaded.
    func practiceObligations(from date: Date, days: Int = 22) -> [StudyBlock] {
        let cal = StudyClock.calendar
        let first = cal.startOfDay(for:date)
        var result = [StudyBlock]()
        if let term = shelf.timetable?.current {
            for lesson in term.lessons() where lesson.end > first && lesson.start < first.addingTimeInterval(Double(days)*86400) {
                result.append(StudyBlock(id:"class:\(lesson.id)",title:lesson.course.name,start:lesson.start,minutes:lesson.minutes))
            }
        }
        for row in shelf.records {
            switch row.kind {
            case .schedule:
                let clock = cal.dateComponents([.hour,.minute], from:row.date)
                for index in 0..<days {
                    let day = first.addingTimeInterval(Double(index) * 86400)
                    guard ToolDates.occurrence(first:row.date,last:row.until,intervalWeeks:row.every,on:day,calendar:cal),
                          let start = cal.date(bySettingHour:clock.hour ?? 0, minute:clock.minute ?? 0, second:0, of:day)
                    else { continue }
                    result.append(StudyBlock(id:"class:\(row.id):\(index)",title:row.title,start:start,minutes:row.minutes))
                }
            case .calendar, .countdown, .jobs:
                if row.kind == .jobs && row.stage == "已结束" { continue }
                result.append(StudyBlock(id:"local:\(row.id)",title:row.title,start:row.date,minutes:row.minutes))
            default: break
            }
        }
        return result
    }
}

struct PracticeScheduleSheet: View {
    let book: StudyBook
    let item: StudyStep
    let status: StudyProgress?
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var intention: String
    @State private var duration: Int
    @State private var lead: Int
    @State private var custom: Bool
    @State private var relaxed = false
    @State private var at: Date
    @State private var chosen: Date?
    @State private var confirm = false
    @State private var snapshot = Date()
    @State private var obligations = [StudyBlock]()
    @State private var storageIssue: String?
    @State private var diary = CampusDiary()
    @State private var checked = false
    @State private var options = [Date]()

    init(book:StudyBook, item:StudyStep, status:StudyProgress?) {
        self.book = book
        self.item = item
        self.status = status
        let scheduled = status?.scheduled
        _intention = State(initialValue:status?.intention ?? "")
        _duration = State(initialValue:status?.durationMinutes ?? item.minutes)
        _lead = State(initialValue:status?.lead ?? -1)
        _custom = State(initialValue:scheduled.map { $0 > Date() } ?? false)
        _at = State(initialValue:scheduled ?? Date().addingTimeInterval(86400))
    }

    private var durationChoices: [(Int,String)] {
        Set([15,30,45,60,90,120,180,item.minutes,duration]).sorted().map { ($0, "\($0) 分钟") }
    }
    private var reminderChoices: [(Int,String)] {
        let leads = Set([5,10,15,30,60,1440,lead]).filter { $0 > 0 }.sorted()
        return [(-1,"不提醒"), (0,"准时")] + leads.map {
            ($0, $0 == 1440 ? "提前 1 天" : "提前 \($0) 分钟")
        }
    }
    private var selected: Date? { custom ? at : (chosen ?? options.first) }
    private var conflicts: [StudyBlock] {
        guard let date = selected else { return [] }
        return obligations.filter { $0.overlaps(date,minutes:duration) }
    }
    private var canSubmit: Bool {
        guard let start = selected else { return false }
        return checked && !diary.loading && !book.saving && start.addingTimeInterval(-Double(max(0,lead)) * 60) > Date()
            && !conflicts.contains { $0.id.hasPrefix("practice:") } && intention.utf16.count <= 200
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(item.title).font(.headline)
                    TextField("这次想完成哪一小步（可选）",text:$intention,axis:.vertical).lineLimit(2...5)
                    UniSelectionField("练习时长", selection:$duration, durationChoices)
                } footer: {
                    if intention.utf16.count > 200 { Text("目标最多 200 字").foregroundStyle(UniColor.danger) }
                }
                Section {
                    UniChoiceBar("选择时间",selection:$custom, [(false,"推荐空档"),(true,"手动指定")])
                    if custom {
                        UniDateField("开始时间",selection:$at, in:Date()...)
                    } else {
                        if options.isEmpty {
                            Text("未来三周没有合适的空档。可以缩短练习或放宽时段。")
                        } else { slots }
                        Button(relaxed ? "按每周偏好查找" : "也看看其他时间") { relaxed.toggle() }
                    }
                } header: {
                    Text("北京时间")
                } footer: {
                    if !checked || diary.loading { Text("正在核对课程、邀约与其他日程…") }
                    else if let storageIssue { Text(storageIssue).foregroundStyle(UniColor.danger) }
                    else if !custom { Text("已避开本机课程、校园安排与其他练习，前后各留 10 分钟。") }
                }
                Section {
                    UniSelectionField("站内提醒", selection:$lead, reminderChoices)
                    if let selected, selected.addingTimeInterval(-Double(max(lead,0))*60) <= Date() {
                        Text("提醒或练习已过期，请重新选择。").foregroundStyle(UniColor.danger)
                    }
                    if !conflicts.isEmpty {
                        Text("时间重叠  ·  " + conflicts.prefix(3).map(\.title).joined(separator:"、")).foregroundStyle(UniColor.secondary)
                        if conflicts.contains(where:{ $0.id.hasPrefix("practice:") }) {
                            Text("这段时间已经有其他成长练习，请另选时间。").font(.footnote)
                        }
                    }
                    if let issue = book.editIssue { Text(issue).foregroundStyle(UniColor.danger) }
                }
            }
            .navigationTitle("安排一次练习").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                UniTopItem(placement:.confirmationAction) {
                    Button("加入日程") {
                        if conflicts.isEmpty && storageIssue == nil { save() } else { confirm = true }
                    }.disabled(!canSubmit)
                }
            }
            .uniConfirmationDialog("未能确认这段时间完全空闲，仍然保存？",isPresented:$confirm,titleVisibility:.visible) {
                Button("仍然保存") { save() }
                Button("取消",role:.cancel) {}
            }
        }
        .tint(studyGreen)
        .interactiveDismissDisabled(book.saving)
        .environment(\.timeZone,StudyClock.calendar.timeZone)
        .task(id: auth.authenticationRevision) {
            checked = false
            guard auth.profile?.id == book.owner else { dismiss(); return }
            await diary.refresh(auth, excluding: [.practice])
            guard !Task.isCancelled else { return }
            recompute()
            checked = true
        }
        .onChange(of:custom) { _, value in
            if value { at = chosen ?? options.first ?? at }
            recompute()
        }
        .onChange(of:at) { _,_ in if custom { recompute() } }
        .onChange(of:relaxed) { _,_ in recompute() }
        .onChange(of:duration) { _,_ in recompute() }
        .onChange(of:lead) { _,_ in recompute() }
    }

    private var slots: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:9) {
                ForEach(options,id:\.self) { time in
                    let on = selected == time
                    Button { chosen = time } label: {
                        VStack(alignment:.leading,spacing:5) {
                            Text(time,format:.dateTime.month().day().weekday()).font(.footnote)
                            Text(time,format:.dateTime.hour().minute()).font(.headline.monospacedDigit())
                        }
                        .foregroundStyle(on ? Color.white : .primary).padding(12)
                        .background(on ? UniColor.jadeFill : Color(uiColor:.secondarySystemFill),in:RoundedRectangle(cornerRadius:13))
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func recompute() {
        let local = ToolLibrary(owner:book.owner)
        let other = book.workspace?.progress.filter { $0.id != item.id }.compactMap(\.obligation) ?? []
        storageIssue = local.error ?? diary.warning
        snapshot = Date()
        obligations = local.practiceObligations(from:custom ? at : snapshot) + other + diary.agenda.rows.filter(\.blocksTime).map(\.block)
        if !custom {
            let old = chosen
            let preferred = relaxed ? StudyPreferences() : (book.workspace?.preferences ?? StudyPreferences())
            options = StudyClock.suggestions(after:snapshot,minutes:duration,lead:lead,preferences:preferred,busy:obligations)
            chosen = old.flatMap { options.contains($0) ? $0 : nil }
        }
    }

    private func save() {
        guard let start = selected, canSubmit else { return }
        Task {
            if await book.save(auth,action:{
                _ = try await APIClient.shared.updateStudy(step:item, previous:status, state:.active,
                    intention:intention,at:start,duration:duration,lead:lead >= 0 ? lead : nil)
            }) { dismiss() }
        }
    }
}
