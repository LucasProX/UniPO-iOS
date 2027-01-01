import SwiftUI
import UniPOCore
import UniPOUI

struct ToolAgenda: View {
    let kind: ToolKind
    @EnvironmentObject private var library: ToolLibrary
    @StateObject private var work = ToolWork()
    @State private var selectedDay = Date()
    @State private var filtering = false
    @State private var editor: ToolRecord?
    @State private var removing: ToolRecord?
    @State private var stage = "全部"
    @State private var editingError = false

    init(kind:ToolKind,day:Date? = nil,record:ToolRecord? = nil) {
        self.kind = kind
        _selectedDay = State(initialValue:day ?? Date())
        _filtering = State(initialValue:day != nil)
        _editor = State(initialValue:record?.kind == kind ? record : nil)
    }

    private var records: [ToolRecord] {
        library.shelf.records.filter { $0.kind == kind }.sorted { $0.date < $1.date }
    }

    private var matches: [ToolRecord] {
        if kind == .jobs { return records.filter { stage == "全部" || $0.stage == stage } }
        guard filtering else { return records }
        if kind == .schedule {
            return records.filter {
                ToolDates.occurrence(first: $0.date, last: $0.until, intervalWeeks: $0.every, on: selectedDay)
            }.sorted { clock($0.date) < clock($1.date) }
        }
        if kind == .calendar {
            return records.filter {
                AgendaTiming.covers(selectedDay,from:$0.date,to:$0.date.addingTimeInterval(Double($0.minutes)*60))
            }
        }
        return records.filter { Calendar.current.isDate($0.date, inSameDayAs: selectedDay) }
    }

    private func clock(_ date: Date) -> Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }

    private var addTitle: String {
        switch kind {
        case .schedule: return "添加课程"
        case .jobs: return "记录投递"
        case .countdown: return "创建倒计时"
        default: return "添加个人校历事件"
        }
    }

    var body: some View {
        UniEditor {
            Section {
                Button { editor = ToolRecord(kind: kind, date: filtering ? selectedDay : Date()) } label: {
                    Label(addTitle, systemImage: "plus.circle.fill").frame(minHeight: 44)
                }
                if kind == .schedule || kind == .calendar {
                    Toggle(kind == .calendar ? "按日期查看日程" : "按日期查看", isOn: $filtering)
                    if filtering {
                        UniMonthCalendar(selection: $selectedDay)
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    }
                } else if kind == .jobs {
                    UniSelectionField("进度", selection: $stage, values: ["全部"] + ToolRecordEditor.stages, inline: true) { $0 }
                }
            } footer: {
                if kind == .calendar {
                    Text("按日期查看本机和校园安排。导出只包含本机记录，校历以学校公布为准。")
                }
                if kind == .jobs { Text("在这里追踪投递状态与下一次跟进时间，不会向公司发送简历。") }
                if library.guest { Text("访客记录对本机其他访客可见。") }
            }

            Section(kind == .calendar ? "个人校历 · \(matches.count) 项" : "共 \(matches.count) 项") {
                if matches.isEmpty {
                    UniEmptyState(icon: kind.info.icon, title: filtering ? "这天没有安排" : "暂无记录", message: "点上方「\(addTitle)」开始")
                }
                ForEach(matches) { item in
                    Button { editor = item } label: { row(item) }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("删除", role: .destructive) { removing = item }
                        }
                }
            }

            if !matches.isEmpty {
                Button { export(matches) } label: {
                    Label(kind == .jobs ? "导出当前投递清单" : kind == .calendar ? "导出个人校历" : "导出当前列表到日历文件",
                          systemImage: "square.and.arrow.up")
                }
            }
            if kind == .calendar {
                if !library.guest { CampusDiarySection(day: filtering ? selectedDay : nil) }
                SchoolCalendarSection()
            }
        }
        .fullScreenCover(item: $editor) { record in
            ToolRecordEditor(item: record, guest: library.guest, originalRecords: records) { updated in
                if library.update({ state in
                    state.records.removeAll { $0.id == updated.id }
                    state.records.append(updated)
                }) {
                    if filtering {
                        selectedDay = kind == .calendar ? AgendaTiming.selectedDay(selectedDay,from:updated.date,
                            to:updated.date.addingTimeInterval(Double(updated.minutes)*60)) : updated.date
                    }
                    if kind == .jobs, stage != "全部" { stage = updated.stage }
                    editor = nil
                } else { editingError = true }
            } delete: {
                if library.update({ state in state.records.removeAll { $0.id == record.id } }) {
                    editor = nil
                } else { editingError = true }
            }
            .uniAlert("记录未保存，请稍后重试", isPresented: $editingError) { Button("知道了") { library.error = nil } }
        }
        .uniConfirmationDialog("删除这条记录？删除后无法恢复。", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { record in
            Button("删除", role: .destructive) { library.update { $0.records.removeAll { $0.id == record.id } } }
        }
        .toolFlow(work)
        .environment(\.timeZone,kind == .calendar ? StudyClock.calendar.timeZone : .current)
    }

    private func row(_ item: ToolRecord) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(item.title).uniFont(17, weight: .semibold).foregroundStyle(UniColor.ink)
            if item.kind == .jobs { UniChip(item.stage, tint: UniColor.blue) }
            if item.kind == .schedule {
                Text("\(item.every == 1 ? "每周" : "隔周")\(item.date.formatted(.dateTime.weekday(.wide).hour().minute())) · \(item.minutes) 分钟")
                Text("\(item.date.formatted(date: .numeric, time: .omitted)) – \(item.until.formatted(date: .numeric, time: .omitted))")
            } else if kind == .calendar {
                let end = item.date.addingTimeInterval(Double(item.minutes)*60)
                let span = AgendaTiming.continuation(on:filtering ? selectedDay : nil,from:item.date,to:end)
                Text(span ?? ActivityTime.range(ActivityTime.iso(item.date),ActivityTime.iso(end)))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let lead = item.lead {
                    Label(AgendaTiming.label(lead) + (AgendaTiming.valid(at:item.date,lead:lead) ? "" : " · 已过"),
                          systemImage:"bell").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    let days = ToolDates.days(from: ctx.date, to: item.date)
                    let minutes = Int(ceil(item.date.timeIntervalSince(ctx.date) / 60))
                    let today = minutes > 0 ? "今天 · 还有 \(minutes / 60) 小时 \(minutes % 60) 分钟" : "今天 · 时间已到"
                    Text((item.kind == .jobs ? "跟进 · " : "") + (days == 0 ? today : days < 0 ? "已过 \(-days) 天" : "还有 \(days) 天"))
                        .uniFont(16, weight: .bold).foregroundStyle(minutes <= 0 ? UniColor.secondary : UniColor.blue)
                }
                Text(item.date.formatted(date: .abbreviated, time: .shortened))
            }
            if !item.detail.isEmpty { Text(item.detail).foregroundStyle(UniColor.inkSoft) }
            if item.kind == .calendar {
                Text("来源 · " + ((item.source ?? "").isEmpty ? "个人记录" : item.source ?? ""))
                    .uniFont(13).foregroundStyle(UniColor.inkSoft)
            }
        }
        .uniFont(14)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle())
    }

    private func export(_ list: [ToolRecord]) {
        if kind == .jobs {
            let rows = list.map { "\($0.title) · \($0.stage)\n跟进 \($0.date.formatted())\n\($0.detail)" }
            work.output = ToolOutput(name: "投递清单.txt", data: Data(rows.joined(separator: "\n\n").utf8))
            return
        }
        let events = list.map { item in
            ToolDocuments.calendarEvent(id: item.id, title: item.title, location: item.detail,
                                        start: item.date, end: item.date.addingTimeInterval(TimeInterval(item.minutes * 60)),
                                        weeks: item.kind == .schedule ? item.every : nil,
                                        repeatUntil: Calendar.current.date(byAdding: .day, value: 1,
                                                                          to: Calendar.current.startOfDay(for: item.until))?.addingTimeInterval(-1))
        }
        let calendar = (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//UniPO//Student//ZH"] +
                        events + ["END:VCALENDAR", ""]).joined(separator: "\r\n")
        let preview = list.map { "\($0.title) · \($0.date.formatted())\n\($0.detail)" }.joined(separator: "\n\n")
        work.output = ToolOutput(name: kind.info.name + ".ics", data: Data(calendar.utf8),
                                 caption: kind == .schedule ? "导出所列课程的完整重复周期" : "共 \(list.count) 项",
                                 previewText: preview)
    }
}

private struct ToolRecordEditor: View {
    static let stages = ["准备中", "已投递", "笔试", "面试", "录用", "已结束"]
    @State var item: ToolRecord
    let guest: Bool
    let originalRecords: [ToolRecord]
    let save: (ToolRecord) -> Void
    let delete: () -> Void
    @State private var confirmDelete = false
    @State private var requesting = false
    @State private var checking = false
    @State private var warning: String?
    @State private var visible = false
    @Environment(\.dismiss) private var dismiss

    private var conflict: String? {
        func course(_ record: ToolRecord) -> ToolDates.Course {
            ToolDates.Course(first: record.date, last: record.until, interval: record.every, minutes: record.minutes)
        }
        return originalRecords.first { $0.id != item.id && ToolDates.conflict(course($0), course(item)) }?.title
    }

    private var crossesDay: Bool {
        let calendar = Calendar.current
        return calendar.component(.hour, from: item.date) * 60 +
            calendar.component(.minute, from: item.date) + item.minutes > 1440
    }

    private var valid: Bool {
        !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (item.kind != .schedule || (!crossesDay && ToolDates.days(from: item.date, to: item.until) >= 0))
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    TextField(item.kind == .jobs ? "公司与岗位" : "名称", text: $item.title)
                    TextField(item.kind == .jobs ? "渠道、联系人或下一步" : "地点或备注", text: $item.detail, axis: .vertical)
                    if item.kind == .calendar {
                        TextField("校历来源（如通知名称或发布日期）", text: Binding(
                            get: { item.source ?? "" }, set: { item.source = $0 }
                        ))
                    }
                    if item.kind == .jobs {
                        UniSelectionField("当前状态", selection: $item.stage, values: Self.stages, inline: true) { $0 }
                    }
                    UniDateField(item.kind == .jobs ? "下次跟进" : item.kind == .schedule ? "第一次课" : "时间", selection: $item.date)
                    if item.kind != .schedule {
                        UniCounter("持续 \(item.minutes) 分钟",value:$item.minutes,in:1...1440,step:5)
                        if item.kind != .jobs || item.stage != "已结束" {
                            AgendaAlertPicker(lead:$item.lead,requesting:$requesting,date:item.date)
                            if let warning { Text(warning).font(.footnote).foregroundStyle(UniColor.danger) }
                        }
                    }
                    if item.kind == .schedule {
                        UniSelectionField("重复", selection: $item.every, [(1, "每周"), (2, "隔周")], inline: true)
                        UniDateField("最后上课日", selection: $item.until, in: Calendar.current.startOfDay(for: item.date)..., displayedComponents: .date)
                        UniCounter("每次 \(item.minutes) 分钟", value: $item.minutes, in: 5...480, step: 5)
                        Text("第一次课决定星期和单双周。").uniFont(13)
                        if crossesDay { Text("跨天课程请分开录入。").foregroundStyle(UniColor.danger) }
                        if let conflict {
                            Text("与「\(conflict)」上课时间重叠，请核对后再保存。").foregroundStyle(UniColor.danger)
                        }
                    }
                } footer: {
                    if guest { Text("本机所有访客都能看到这条记录。") }
                }
                if originalRecords.contains(where: { $0.id == item.id }) {
                    Button("删除", role: .destructive) { confirmDelete = true }
                        .uniConfirmationDialog("删除这条记录？删除后无法恢复。", isPresented: $confirmDelete,
                                            titleVisibility: .visible) {
                            Button("删除", role: .destructive, action: delete)
                        }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(checking)
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .onChange(of:item.lead) { _,_ in warning = nil }
            .onChange(of: item.date) { _, value in
                warning = nil
                if item.until < value { item.until = value }
            }
            .navigationTitle(item.kind.info.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(checking) }
                UniTopItem(placement: .confirmationAction) {
                    Button("保存") { Task { await submit() } }.disabled(!valid || checking || requesting)
                }
            }
        }
        .interactiveDismissDisabled(checking)
    }

    private func submit() async {
        guard valid, !checking, !requesting, visible else { return }
        checking = true
        defer { checking = false }
        if item.kind != .schedule, item.lead != nil, item.kind != .jobs || item.stage != "已结束" {
            guard await CourseAlerts.shared.authorize() else { warning = "请允许系统通知，或选择不提醒。"; return }
            guard AgendaTiming.valid(at:item.date,lead:item.lead) else { warning = "提醒时间已过，请重新选择。"; return }
        }
        if !Task.isCancelled && visible { save(item) }
    }
}
