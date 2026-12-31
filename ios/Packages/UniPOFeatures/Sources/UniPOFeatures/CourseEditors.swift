import SwiftUI
import UniPOCore
import UniPOUI

enum LessonAction { case move, modify, drop, remove }

struct CourseInfo: View {
    let lesson: CampusLesson
    let look: CourseLook
    let select:(LessonAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme

    private var item: CampusCourse { lesson.course }
    private var tint: Color { look.tones[item.color].ink }
    private var labelInk: Color { look.tones[item.color].edge(scheme) }
    private var when: String {
        let calendar = StudyClock.calendar
        let month = calendar.component(.month,from:lesson.start)
        let day = calendar.component(.day,from:lesson.start)
        return "\(month) 月 \(day) 日 · 周\(CampusTerm.weekdays[item.day-1])"
    }
    private var periods: String {
        item.first == item.last ? "第 \(item.first) 节" : "第 \(item.first)–\(item.last) 节"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    ticket
                    actions
                }
                .padding(.horizontal,18).padding(.top,12).padding(.bottom,25)
                .frame(maxWidth:660).frame(maxWidth:.infinity)
            }
            .background(UniColor.paper.ignoresSafeArea())
            .navigationTitle("课程详情").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement:.cancellationAction) { Button("关闭") { dismiss() } } }
        }.tint(labelInk)
    }

    private var ticket: some View {
        VStack(alignment:.leading,spacing:0) {
            heading
            VStack(alignment:.leading,spacing:18) {
                if !item.place.isEmpty || !item.teacher.isEmpty {
                    fieldLayout {
                        if !item.place.isEmpty { field("上课地点",value:item.place,symbol:"mappin.and.ellipse") }
                        if !item.teacher.isEmpty { field("授课老师",value:item.teacher,symbol:"person") }
                    }
                }
                fieldLayout {
                    field("上课周次",value:item.weekLabel,symbol:"calendar")
                    field("课前提醒",value:AgendaTiming.label(item.lead),symbol:item.lead < 0 ? "bell.slash" : "bell")
                }
            }
            .padding(.horizontal,20).padding(.top,20).padding(.bottom,item.notes.isEmpty ? 22 : 12)
            if !item.notes.isEmpty {
                perforation
                VStack(alignment:.leading,spacing:8) {
                    Label("备注",systemImage:"pencil.line")
                        .font(.subheadline.weight(.medium)).foregroundStyle(labelInk)
                    Text(verbatim:item.notes).font(.body).lineSpacing(5).foregroundStyle(UniColor.inkSoft)
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
                .padding(.horizontal,20).padding(.top,9).padding(.bottom,22)
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(UniColor.surface)
        .clipShape(RoundedRectangle(cornerRadius:UniRadius.card,style:.continuous))
    }

    private var heading: some View {
        VStack(alignment:.leading,spacing:15) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) { dateLabels }.fixedSize(horizontal:true,vertical:true)
                VStack(alignment:.leading,spacing:6) { dateLabels }
            }
            Text(verbatim:item.name)
                .font(.title.bold()).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                .textSelection(.enabled).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("course.info.name")
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.firstTextBaseline,spacing:13) { times }.fixedSize(horizontal:true,vertical:true)
                VStack(alignment:.leading,spacing:5) { times }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal,20).padding(.vertical,21)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(alignment:.bottomTrailing) {
            if !size.isAccessibilitySize {
                CourseTicketDrawing().frame(width:107,height:108)
                    .offset(x:9,y:9).opacity(0.18)
            }
        }
        .clipped()
        .background(tint)
    }

    @ViewBuilder private var dateLabels: some View {
        Text("第 \(lesson.week) 周").font(.subheadline.bold()).monospacedDigit()
            .padding(.horizontal,9).padding(.vertical,4)
            .background(.white.opacity(0.14),in:RoundedRectangle(cornerRadius:7,style:.continuous))
        Text(when).font(.subheadline.weight(.medium)).fixedSize(horizontal:false,vertical:true)
    }

    @ViewBuilder private var times: some View {
        Text(lesson.clock).font(.system(.title2,design:.rounded,weight:.semibold)).monospacedDigit()
        Text(periods).font(.subheadline.weight(.medium))
    }

    private var fieldLayout: AnyLayout {
        size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:17))
                         : AnyLayout(HStackLayout(alignment:.top,spacing:17))
    }

    private func field(_ label: String, value: String, symbol: String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Label(label,systemImage:symbol).font(.footnote.weight(.medium)).foregroundStyle(UniColor.secondary)
            Text(verbatim:value).font(.body.weight(.semibold)).foregroundStyle(UniColor.ink)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
    }

    private var perforation: some View {
        Canvas { context, bounds in
            let middle = bounds.height/2
            var seam = Path()
            seam.move(to:CGPoint(x:17,y:middle))
            seam.addLine(to:CGPoint(x:bounds.width-17,y:middle))
            context.stroke(seam,with:.color(UniColor.tertiary.opacity(0.35)),
                           style:StrokeStyle(lineWidth:0.85,dash:[4,4]))
            for x in [CGFloat.zero,bounds.width] {
                context.fill(Path(ellipseIn:CGRect(x:x-8,y:middle-8,width:16,height:16)),with:.color(UniColor.paper))
            }
        }.frame(height:18).accessibilityHidden(true)
    }

    private var actions: some View {
        VStack(alignment:.leading,spacing:12) {
            adjustment(single:true)
            Divider()
            adjustment(single:false)
        }.padding(.horizontal,5)
    }

    private func adjustment(single: Bool) -> some View {
        let name = single ? "调到其他时间或教室" : "编辑课程与周次"
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                     : AnyLayout(HStackLayout(spacing:14))
        return layout {
            Button { select(single ? .move : .modify) } label: {
                VStack(alignment:.leading,spacing:7) {
                    Text(single ? "仅这一次" : "整门课").font(.footnote).foregroundStyle(UniColor.secondary)
                    HStack(spacing:8) {
                        Image(systemName:single ? "arrow.triangle.2.circlepath" : "square.and.pencil")
                        Text(name).fixedSize(horizontal:false,vertical:true)
                    }.font(.body.weight(.semibold)).foregroundStyle(labelInk)
                }
                .frame(maxWidth:.infinity,minHeight:54,alignment:.leading).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale:0.98))
            .accessibilityLabel(name)
            .accessibilityIdentifier(single ? "course.info.move" : "course.info.edit")
            Button(role:.destructive) { select(single ? .drop : .remove) } label: {
                Text(single ? "停课一次" : "全部删除")
                    .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.danger)
                    .padding(.horizontal,4).frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton())
            .fixedSize(horizontal:!size.isAccessibilitySize,vertical:true)
        }
    }
}

/// A faint line drawing of a stack of books on the edge of the course ticket.
private struct CourseTicketDrawing: View {
    var body: some View {
        Canvas { context, bounds in
            context.scaleBy(x:bounds.width/110,y:bounds.height/110)
            let pen = StrokeStyle(lineWidth:1.8,lineCap:.round,lineJoin:.round)
            func line(_ points: [CGPoint]) {
                var path = Path()
                path.addLines(points)
                context.stroke(path,with:.color(.white),style:pen)
            }
            line([.init(x:10,y:48),.init(x:52,y:34),.init(x:95,y:48),.init(x:53,y:64),.init(x:10,y:48)])
            line([.init(x:12,y:48),.init(x:12,y:61),.init(x:53,y:78),.init(x:95,y:62),.init(x:95,y:48)])
            line([.init(x:53,y:64),.init(x:53,y:78)])
            line([.init(x:61,y:68),.init(x:88,y:58)])
            line([.init(x:28,y:68),.init(x:9,y:75),.init(x:53,y:93),.init(x:102,y:74),.init(x:80,y:68)])
            line([.init(x:9,y:75),.init(x:9,y:87),.init(x:53,y:105),.init(x:102,y:86),.init(x:102,y:74)])
            line([.init(x:73,y:83),.init(x:73,y:99),.init(x:78,y:94),.init(x:83,y:95),.init(x:83,y:81)])
            line([.init(x:37,y:47),.init(x:52,y:42),.init(x:69,y:48),.init(x:53,y:54),.init(x:37,y:47)])
            line([.init(x:26,y:16),.init(x:27,y:28)])
            line([.init(x:19,y:23),.init(x:34,y:21)])
            line([.init(x:73,y:11),.init(x:75,y:24)])
            line([.init(x:66,y:19),.init(x:82,y:16)])
        }.accessibilityHidden(true)
    }
}

struct CourseEditor: View {
    let term: CampusTerm
    let request: CourseEditRequest
    let look: CourseLook
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let commit: (CampusTerm) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ToolLibrary
    @State private var value: CampusCourse
    @State private var message: String?
    @State private var waiting = false
    @State private var reminderWarning = false
    @State private var discard = false
    @State private var repeatWeeks = false
    @ScaledMetric(relativeTo:.footnote) private var shortcutWidth: CGFloat = 54
    @ScaledMetric(relativeTo:.body) private var numberWidth: CGFloat = 32

    init(term:CampusTerm,request:CourseEditRequest,look:CourseLook,commit:@escaping (CampusTerm) throws -> Void) {
        self.term = term
        self.request = request
        self.look = look
        self.commit = commit
        _value = State(initialValue:request.course)
    }

    private var issue: String? {
        do { _ = try updated() } catch { return error.localizedDescription }
        if !term.reminderAvailable(for:value) { return "所选周次的提醒时间均已过，请重新选择或关闭提醒。" }
        return nil
    }
    private var overlap: String? {
        let local = library.shelf.records.compactMap { row -> StudyBlock? in
            guard [.calendar,.countdown,.jobs].contains(row.kind),
                  row.kind != .jobs || row.stage != "已结束" else { return nil }
            return StudyBlock(id:row.id.uuidString,title:row.title,start:row.date,minutes:row.minutes)
        }
        return term.scheduleOverlap(value,local:local)
    }
    private var title: String {
        request.week != nil ? "单次调课" : request.original == nil ? "添加课程" : "编辑课程"
    }

    private var weekdayOptions: [(Int, String)] {
        CampusTerm.weekdays.enumerated().map { ($0.offset + 1, "周" + $0.element) }
    }

    private var startOptions: [(Int, String)] {
        term.hours.enumerated().map { ($0.offset + 1, "第 \($0.offset + 1) 节  \($0.element.start)") }
    }

    private var endOptions: [(Int, String)] {
        term.hours.enumerated().compactMap { index, period in
            guard index + 1 >= value.first else { return nil }
            return (index + 1, "第 \(index + 1) 节  \(period.end)")
        }
    }

    private var periodSelection: Binding<Int> {
        Binding(get: { value.first }, set: { first in
            guard first > 0, first <= term.hours.count else { return }
            value.first = first
            if value.last < first { value.last = first }
        })
    }

    var body: some View {
        let validation = issue
        NavigationStack {
            UniEditor {
                Section {
                    TextField("课程名",text:$value.name,axis:.vertical).lineLimit(1...4)
                        .accessibilityIdentifier("course.editor.name")
                    TextField("教室或地点",text:$value.place,axis:.vertical).lineLimit(1...3)
                    TextField("老师（选填）",text:$value.teacher)
                    TextField("备注（选填）",text:$value.notes,axis:.vertical).lineLimit(2...6)
                }
                Section {
                    UniSelectionField("星期", selection: $value.day, weekdayOptions)
                    UniSelectionField("开始", selection: periodSelection, startOptions)
                    UniSelectionField("结束", selection: $value.last, endOptions)
                    let last = term.occurrences(of:value).last?.start ?? Date.distantPast
                    UniSelectionField("课前提醒", selection: $value.lead,
                                      AgendaAlertPicker.choices(at: last, selected: value.lead), inline: true,
                                      isEnabled: { $0 == -1 || AgendaTiming.valid(at: last, lead: $0) })
                } footer: {
                    if value.lead >= 0 {
                        Text("提醒按当前学期排入本机通知，优先最近 48 次。打开应用时更新。")
                    }
                }
                if let index = request.cellWeek {
                    Section {
                        UniChoiceBar("上课周次",selection:$repeatWeeks, [(false,"仅第 \(index) 周"),(true,"设置重复")])
                            .onChange(of:repeatWeeks) { _, multiple in
                                if !multiple { value.weeks = [index] }
                            }
                    } footer: {
                        if !repeatWeeks {
                            Text("只添加到你点选的这一周。多周上课请设置重复。")
                        }
                    }
                }
                if request.cellWeek == nil || repeatWeeks { weekPicker }
                Section("颜色") { tonePicker }
                if let overlap { Label(overlap,systemImage:"calendar.badge.exclamationmark").font(.footnote).foregroundStyle(UniColor.secondary) }
            }
            .disabled(waiting)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge:.bottom,spacing:0) {
                if let validation, !value.name.isEmpty {
                    Label(validation,systemImage:"exclamationmark.circle")
                        .font(.footnote).foregroundStyle(UniColor.danger)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .padding(.horizontal,16).padding(.vertical,10).background(UniColor.surface)
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") { if value == request.course { dismiss() } else { discard = true } }
                        .disabled(waiting)
                }
                UniTopItem(placement:.confirmationAction) {
                    Button("保存") {
                        waiting = true
                        Task {
                            let allowed = value.lead < 0 ? true : await CourseAlerts.shared.authorize()
                            waiting = false
                            if allowed { save() }
                            else { reminderWarning = true }
                        }
                    }.disabled(validation != nil || waiting)
                     .accessibilityIdentifier("course.editor.save")
                }
            }
            .alert("未能保存课程",isPresented:Binding(get:{ message != nil },set:{ if !$0 { message = nil } })) {
                Button("继续编辑",role:.cancel) {}
            } message: { Text(message ?? "") }
            .confirmationDialog("系统未允许通知，要关闭提醒并保存课程吗？",isPresented:$reminderWarning,titleVisibility:.visible) {
                Button("不提醒并保存") { value.lead = -1; save() }
                Button("返回编辑",role:.cancel) {}
            }
            .confirmationDialog("放弃课程修改？",isPresented:$discard,titleVisibility:.visible) {
                Button("放弃",role:.destructive) { dismiss() }
                Button("继续编辑",role:.cancel) {}
            }
        }.interactiveDismissDisabled(value != request.course || waiting)
    }

    private var tonePicker: some View {
        let tones = look.tones
        let columns = typeSize >= .accessibility3 ? 1 : typeSize >= .xxLarge ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 12) {
            ForEach(tones.indices, id: \.self) { index in
                let tone = tones[index]
                let selected = value.color == index
                Button { value.color = index } label: {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 5))
                    layout {
                        Circle().fill(tone.ink).frame(width: 29, height: 29)
                            .overlay {
                                if scheme == .dark {
                                    Circle().strokeBorder(tone.edge(scheme), lineWidth: 1)
                                }
                                if selected {
                                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        Text(tone.name).uniFont(13, weight: selected ? .semibold : .regular)
                            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tone.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("course.editor.color.\(index)")
            }
        }
    }

    private var weekPicker: some View {
        let current = term.week()
        let shape = RoundedRectangle(cornerRadius:UniRadius.control,style:.continuous)
        return Section {
            if request.week == nil {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:max(48,shortcutWidth)),spacing:6)],spacing:6) {
                    ForEach(["每周","单周","双周","清空"],id:\.self) { item in
                        Button {
                            value.weeks = (1...term.length).filter { n in
                                item == "每周" || item == "单周" && n % 2 == 1 || item == "双周" && n % 2 == 0
                            }
                        } label: {
                            Text(item).font(.footnote.weight(.medium))
                                .frame(maxWidth:.infinity,minHeight:44)
                                .background(UniColor.link.opacity(0.09),in:shape)
                                .contentShape(shape)
                        }.buttonStyle(TactileButton(scale:0.96)).foregroundStyle(UniColor.link)
                    }
                }
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:max(44,numberWidth)),spacing:6)],spacing:6) {
                ForEach(1...term.length,id:\.self) { n in
                    let selected = value.weeks.contains(n)
                    Button {
                        if request.week != nil { value.weeks = [n] }
                        else if selected { value.weeks.removeAll { $0 == n } }
                        else { value.weeks.append(n); value.weeks.sort() }
                    } label: {
                        Text("\(n)").monospacedDigit().lineLimit(1).fontWeight(selected ? .semibold : .regular)
                            .padding(.vertical,9)
                            .frame(maxWidth:.infinity,minHeight:44)
                            .foregroundStyle(selected ? Color.white : .primary)
                            .background(selected ? UniColor.actionFill : Color(uiColor:.secondarySystemFill), in:shape)
                            .overlay(alignment:.bottom) {
                                if n == current {
                                    Capsule().fill(selected ? Color.white : UniColor.link)
                                        .frame(width:13,height:3).padding(.bottom,4)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(shape)
                    }.buttonStyle(TactileButton(scale:0.96))
                        .accessibilityLabel(n == current ? "第 \(n) 周，本周" : "第 \(n) 周")
                        .accessibilityIdentifier("course.editor.week.\(n)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        } header: { Text("周次   \(value.weekLabel)").fixedSize(horizontal:false,vertical:true) } footer: {
            if (1...term.length).contains(current) { Text("短横线标记本周（第 \(current) 周）。") }
            if let week = request.week { Text("仅调整第 \(week) 周的一次课，原有其他周次保持不变。") }
        }
    }

    private func updated() throws -> CampusTerm {
        try term.editing(request.original,onlyWeek:request.week,replacement:value)
    }

    private func save() {
        do {
            let result = try updated()
            guard term.reminderAvailable(for:value) else { message = "提醒时间已过，请重新选择或关闭提醒。"; return }
            try commit(result)
            dismiss()
        }
        catch { message = error.localizedDescription }
    }
}

struct CourseList: View {
    @Environment(\.dismiss) private var dismiss
    @State private var current: CampusTerm
    let week: Int
    let look: CourseLook
    let commit: (CampusTerm) throws -> Void
    @State private var query = ""
    @State private var editing: CourseEditRequest?
    @State private var removing: CampusCourse?
    @State private var issue: String?

    init(term:CampusTerm,week:Int,look:CourseLook,commit:@escaping (CampusTerm) throws -> Void) {
        _current = State(initialValue:term)
        self.week = week
        self.look = look
        self.commit = commit
    }

    private var matches: [CampusCourse] {
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return current.courses.filter {
            text.isEmpty || [$0.name, $0.place, $0.teacher].contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                let found = matches
                ForEach(1...7,id:\.self) { day in
                    let rows = found.filter { $0.day == day }.sorted { $0.first < $1.first }
                    if !rows.isEmpty {
                        Section("周" + CampusTerm.weekdays[day-1]) {
                            ForEach(rows) { row in
                                Button { editing = .init(course:row,original:row.id,week:nil) } label: {
                                    CourseRow(course:row, caption:"\(row.first)-\(row.last) 节  " + row.weekLabel, look:look)
                                }
                                .buttonStyle(.plain).swipeActions(allowsFullSwipe:false) {
                                    Button("删除",role:.destructive) { removing = row }
                                }
                            }
                        }
                    }
                }
                if current.courses.isEmpty {
                    UniFeedback("尚未添加课程",systemImage:"calendar",
                                           description:Text("点右上角添加本学期的第一门课。"))
                        .listRowBackground(Color.clear)
                } else if found.isEmpty {
                    UniFeedback.search(text:query).listRowBackground(Color.clear)
                }
            }
            .navigationTitle("全部课程").navigationBarTitleDisplayMode(.inline)
            .uniSearchBar(text: $query, prompt: "课程名、老师或教室")
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("关闭") { dismiss() } }
                UniTopItem(placement:.primaryAction) {
                    Button("添加") {
                        let value = CampusCourse(last:min(2,current.hours.count),color:current.courses.count%8,
                                                 weeks:current.initialWeeks(at:week))
                        editing = .init(course:value,original:nil,week:nil)
                    }
                }
            }
            .fullScreenCover(item:$editing) { request in
                CourseEditor(term:current,request:request,look:look) { next in try commit(next);current = next }
            }
            .alert("未能删除课程",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
                Button("知道了",role:.cancel) {}
            } message: { Text(issue ?? "") }
            .confirmationDialog("删除整门课的所有周次？",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),
                                titleVisibility:.visible,presenting:removing) { item in
                Button("全部删除",role:.destructive) {
                    do {
                        let next = try current.editing(item.id,replacement:nil)
                        try commit(next)
                        current = next
                    } catch { issue = error.localizedDescription }
                }
            }
        }
    }
}
