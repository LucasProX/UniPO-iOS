import SwiftUI
import UniPOCore
import UniPOUI

struct CourseSemesters: View {
    @Environment(\.dismiss) private var dismiss
    @State private var book: CampusSchedule
    let commit: (CampusSchedule) -> Bool
    @State private var editor: CampusTerm?
    @State private var deletion: CampusTerm?
    @State private var issue: String?

    init(book:CampusSchedule,commit:@escaping (CampusSchedule) -> Bool) {
        _book = State(initialValue:book)
        self.commit = commit
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    ForEach(book.terms) { term in
                        HStack(spacing:13) {
                            Button {
                                if term.id == book.active { dismiss(); return }
                                do {
                                    var next = book
                                    try next.select(term.id)
                                    try save(next)
                                    dismiss()
                                } catch { issue = error.localizedDescription }
                            } label: {
                                HStack {
                                    Image(systemName:term.id == book.active ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(term.id == book.active ? UniColor.blue : Color.secondary)
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(term.name).font(.headline)
                                        if let status = term.outsideTermLabel() {
                                            Text(status).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                                        }
                                        Text("\(term.start) 起  ·  \(term.length) 周  ·  \(term.courses.count) 门课")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(term.id == book.active ? .isSelected : [])
                            Button { editor = term } label: {
                                Image(systemName:"slider.horizontal.3").frame(width:44,height:44)
                            }.buttonStyle(.borderless).accessibilityLabel("编辑学期与作息，\(term.name)")
                        }
                        .swipeActions(allowsFullSwipe:false) {
                            if book.terms.count > 1 {
                                Button("删除",role:.destructive) { deletion = term }
                            }
                        }
                    }
                } footer: {
                    Text("点按名称切换学期，新建后自动切换。编辑其他学期不会改变当前课表和课前提醒。")
                }
                Button {
                    let current = book.current
                    var term = CampusTerm.blank(now:current.monday(current.length + 6))
                    term.hours = current.hours
                    editor = term
                } label: {
                    Label("新建学期",systemImage:"plus")
                }
            }
            .navigationTitle("学期与作息").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement:.cancellationAction) { UniBarButton(.close) { dismiss() } } }
            .fullScreenCover(item:$editor) { term in
                TermSettings(original:term, adding:!book.terms.contains(where:{ $0.id == term.id })) { value in
                    var next = book
                    try next.save(value)
                    try save(next)
                }
            }
            .uniAlert("未能更新学期",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
                Button("知道了",role:.cancel) {}
            } message: { Text(issue ?? "") }
            .uniConfirmationDialog("删除整个学期？课程和提醒都会移除，原课表将保留在历史版本中。",isPresented:Binding(
                get:{ deletion != nil },set:{ if !$0 { deletion = nil } }),titleVisibility:.visible,presenting:deletion) { row in
                Button("删除「\(row.name)」",role:.destructive) {
                    do {
                        var next = book
                        try next.remove(row.id)
                        try save(next)
                    } catch { issue = error.localizedDescription }
                }
            }
        }
    }

    private func save(_ next:CampusSchedule) throws {
        guard commit(next) else { throw ToolIssue("本机未能保存，请检查可用空间") }
        book = next
        issue = nil
    }
}

private struct TermSettings: View {
    let original: CampusTerm
    let adding: Bool
    let commit: (CampusTerm) throws -> Void
    @State private var value: CampusTerm
    @State private var issue: String?
    @State private var reset = false
    @State private var discard = false
    @Environment(\.dismiss) private var dismiss

    init(original:CampusTerm, adding:Bool, commit:@escaping (CampusTerm) throws -> Void) {
        self.original = original
        self.adding = adding
        self.commit = commit
        _value = State(initialValue:original)
    }

    private var first: Binding<Date> {
        Binding(get:{ StudyClock.date(value.start) ?? Date() },
                set:{ value.start = StudyClock.day(CampusTerm.monday(of:$0)) })
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    TextField("学期名称",text:$value.name,axis:.vertical).lineLimit(1...3)
                    UniDateField("开学第一周",selection:first,displayedComponents:.date)
                    UniCounter("学期长度  \(value.length) 周",value:$value.length,in:1...32)
                } footer: {
                    Text("以所选日期所在周的星期一为起点。更新后按原有周次整体移动课程日期。")
                }
                Section {
                    ForEach(value.hours.indices,id:\.self) { index in
                        periodRow(index)
                    }
                    Button("新增一节") {
                        let last = CampusPeriod.minute(value.hours.last?.end ?? "") ?? 0
                        let from = min(last+10,1394)
                        guard from >= last else { issue = "当天已没有可用时间";return }
                        value.hours.append(.init(start:CampusPeriod.clock(from),end:CampusPeriod.clock(from+45)))
                    }.disabled(value.hours.count == 16)
                    Button("减少最后一节",role:.destructive) { value.hours.removeLast() }.disabled(value.hours.count <= 1)
                    Button("恢复默认作息") { reset = true }
                } header: { Text("每天的上课与下课时间") }
            }
            .scrollDismissesKeyboard(.interactively)
            .environment(\.locale,Locale(identifier:"zh_CN"))
            .environment(\.timeZone,StudyClock.calendar.timeZone)
            .navigationTitle(adding ? "新建学期" : "编辑学期").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") {
                        if value == original { dismiss() } else { discard = true }
                    }
                }
                UniTopItem(placement:.confirmationAction) {
                    Button("保存") {
                        do { try value.validate();try commit(value); dismiss() }
                        catch { issue = error.localizedDescription }
                    }
                }
            }
            .uniConfirmationDialog("恢复为默认的 12 节课作息？",isPresented:$reset,titleVisibility:.visible) {
                Button("恢复默认") { value.hours = CampusPeriod.standard }
            }
            .uniConfirmationDialog("放弃未保存的学期和作息修改？",isPresented:$discard,titleVisibility:.visible) {
                Button("放弃修改",role:.destructive) { dismiss() }
                Button("继续编辑",role:.cancel) {}
            }
            .uniAlert("请检查学期与作息",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
                Button("继续编辑",role:.cancel) {}
            } message: { Text(issue ?? "") }
        }.interactiveDismissDisabled(value != original)
    }

    private func periodRow(_ index: Int) -> some View {
        let title = "第 \(index + 1) 节"
        return ViewThatFits(in:.horizontal) {
            HStack {
                Text(title).font(.subheadline.weight(.medium)).fixedSize()
                Spacer(minLength:8)
                UniDateField("开始",selection:time(index,.start),displayedComponents:.hourAndMinute,compact:true)
                    .fixedSize().accessibilityLabel(title + "上课")
                Text("–")
                UniDateField("结束",selection:time(index,.end),displayedComponents:.hourAndMinute,compact:true)
                    .fixedSize().accessibilityLabel(title + "下课")
            }
            VStack(alignment:.leading,spacing:9) {
                Text(title).font(.headline)
                UniDateField("上课",selection:time(index,.start),displayedComponents:.hourAndMinute)
                    .accessibilityLabel(title + "上课")
                UniDateField("下课",selection:time(index,.end),displayedComponents:.hourAndMinute)
                    .accessibilityLabel(title + "下课")
            }.padding(.vertical,5)
        }
    }

    private enum Bell { case start,end }
    private func time(_ n:Int,_ bell:Bell) -> Binding<Date> {
        let start = StudyClock.calendar.startOfDay(for:Date())
        return Binding {
            guard value.hours.indices.contains(n) else { return start }
            let raw = bell == .start ? value.hours[n].start : value.hours[n].end
            return start.addingTimeInterval(Double(CampusPeriod.minute(raw) ?? 0)*60)
        } set: { date in
            guard value.hours.indices.contains(n) else { return }
            let cal = StudyClock.calendar
            let clock = CampusPeriod.clock(cal.component(.hour,from:date)*60+cal.component(.minute,from:date))
            if bell == .start { value.hours[n].start = clock } else { value.hours[n].end = clock }
        }
    }
}
