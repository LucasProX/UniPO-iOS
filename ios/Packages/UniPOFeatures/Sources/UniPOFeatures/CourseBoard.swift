import SwiftUI
import UniPOCore
import UniPOUI

private enum CoursePanel: String, Identifiable {
    case terms, all, exchange, legacy, calendar, appearance, history, weeks, artwork
    var id:String { rawValue }
}

private struct CourseDiaryDay: Identifiable {
    let date: Date
    var id: Date { date }
}

struct CourseEditRequest: Identifiable {
    let id = UUID()
    let course: CampusCourse
    let original: String?
    let week: Int?
    var cellWeek: Int?
}

struct CourseBoard: View {
    @EnvironmentObject private var library: ToolLibrary
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var viewMark
    @State private var now = Date()
    @State private var look: CourseLook = .sky
    @State private var fold = false
    @State private var launch = false
    @State private var blank = CampusSchedule()
    private var preferences:CoursePreferences? {
        #if DEBUG && targetEnvironment(simulator)
        if fixedSample { return nil }
        #endif
        return CoursePreferences(base:AppConfig.apiBaseURL,owner:library.ownerID)
    }
    private var focus:CourseFocus? { term.nextFocus(now) }
    @State private var dates = CourseDateSelection()
    @State private var todayRequest = 0
    @State private var agendaTarget: String?
    @State private var editing: CourseEditRequest?
    @State private var panel: CoursePanel?
    @State private var selection: CampusLesson?
    @State private var lessonAction: (CampusLesson, LessonAction)?
    @State private var remove: CampusLesson?
    @State private var allWeeks = false
    @State private var layout: CourseLayout = .reading
    @State private var diaryDay: CourseDiaryDay?
    @State private var diaryRecord: ToolRecord?
    @State private var message: String?

    private var book: CampusSchedule { library.shelf.timetable ?? blank }
    private var term: CampusTerm { book.current }
    private var week: Int { dates.week(in: term, now: now) }
    private var selectedDay: Int { displayedDay(week) }
    private var lessons: [CampusLesson] { term.lessons(week:week) }
    private var weekly: Bool { layout != .day && !typeSize.isAccessibilitySize }

    private func displayedDay(_ page: Int) -> Int {
        dates.displayedDay(in:term,week:page,fold:fold && weekly,overview:layout == .week && weekly,now:now)
    }

    private func chooseLayout(_ next: CourseLayout) {
        guard layout != next else { return }
        // Preserve the focused date when switching to the agenda. Grid
        // headings supply their own date and bypass this control.
        if next == .day { dates.browse(week:week,day:selectedDay,now:now) }
        layout = next
    }

    #if DEBUG && targetEnvironment(simulator)
    private var fixedSample = false
    init() {}
    init(sample term: CampusTerm, at instant: Date) {
        fixedSample = true
        _now = State(initialValue:instant)
        _fold = State(initialValue:true)
        _look = State(initialValue:.lake)
        var selection = CourseDateSelection()
        selection.browse(week:term.week(instant),day:1,now:instant)
        _dates = State(initialValue:selection)
    }
    #endif

    var body: some View {
        VStack(spacing:0) {
            header
            if let status = term.outsideTermLabel(now) {
                Button { panel = .terms } label: {
                    HStack(spacing: 8) {
                        Text(status).fontWeight(.semibold).layoutPriority(1)
                        Text(term.name).foregroundStyle(UniColor.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.caption)
                    }.font(.footnote).padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(TactileButton()).accessibilityHint("切换学期")
            }
            UniColor.mist.frame(height:0.5)
            if weekly {
                let next = focus
                if term.courses.isEmpty && verticalSize != .compact { empty }
                let pages = [week - 1,week,week + 1].filter { (1...term.length).contains($0) }
                TabView(selection:Binding(get:{ week }, set:{ if $0 != week { dates.browse(week: $0, now: now) } })) {
                    ForEach(pages,id:\.self) { index in
                        CourseReadingPage(term:term,week:index,now:now,fold:fold,look:look,focus:next,
                                          guest:library.guest,layout:$layout,
                                          day:Binding(get:{ displayedDay(index) }, set:{ dates.browse(week:index, day:$0, now:now) }),
                                          add:{ day,period in create(day:day,period:period,cellWeek:index) },
                                          select:{ selection = $0 }).tag(index)
                    }
                }.tabViewStyle(.page(indexDisplayMode:.never)).id(todayRequest)
            } else {
                if !typeSize.isAccessibilitySize {
                    CourseDayRail(term:term,week:week,now:now,lessons:lessons,days:7,selected:selectedDay,range:nil) {
                        day in
                        if day == selectedDay { layout = .reading }
                        dates.browse(week:week, day:day, now:now)
                    }
                }
                agenda
            }
            UniColor.mist.frame(height:0.5)
            weekFooter
        }
        .background(UniColor.surface)
        .navigationTitle("课程表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopGroup(placement:.topBarTrailing) {
                Button { create() } label: { Image(systemName:"plus").accessibilityLabel("添加课程") }
                actions
            }
        }
        .tint(UniColor.link)
        .fullScreenCover(item:$editing) { request in
            CourseEditor(term:term,request:request,look:look,commit:save)
        }
        .fullScreenCover(item:$diaryDay) { day in
            SchoolSheet { ToolAgenda(kind:.calendar,day:day.date).navigationTitle("我的校历") }
        }
        .fullScreenCover(item:$diaryRecord) { record in
            let day = term.monday(week).addingTimeInterval(Double(selectedDay-1)*86400)
            SchoolSheet {
                ToolAgenda(kind:record.kind,day:record.kind == .calendar ? day : nil,record:record)
                    .navigationTitle(record.kind.info.name)
            }
        }
        .fullScreenCover(item:$selection, onDismiss: continueLessonAction) { lesson in
            CourseInfo(lesson:lesson,look:look) { action in
                lessonAction = (lesson, action)
                selection = nil
            }
        }
        .fullScreenCover(item:$panel) { active in
            switch active {
            case .weeks:
                CourseWeekPicker(term:term,week:week,now:now) { number in
                    dates.browse(week: number, now: now)
                    panel = nil
                }
            case .artwork:
                CourseArtworkSheet(term:term,week:week,look:look)
            case .terms:
                CourseSemesters(book:book) { latest in
                    let reason = latest.terms.count > book.terms.count ? "新建学期前" :
                        latest.terms.count < book.terms.count ? "删除学期前" : "修改学期前"
                    let resetWeek = latest.current != book.current
                    guard library.saveTimetable(latest, previous: book, reason: reason) else { return false }
                    if resetWeek { dates = CourseDateSelection() }
                    return true
                }
            case .history:
                CourseArchivePage { dates = CourseDateSelection() }
            case .appearance:
                appearance
            case .all: CourseList(term:term,week:week,look:look,commit:save)
            case .calendar: SchoolSheet { ToolAgenda(kind:.calendar).navigationTitle("我的校历") }
            case .legacy: SchoolSheet { ToolAgenda(kind:.schedule).navigationTitle("旧版日期课程") }
            case .exchange:
                CourseTransfer(term:term,week:week) { updated in
                    let isNew = updated.id != term.id
                    try saveChanges(updated, reason: "导入课表前")
                    if isNew { dates = CourseDateSelection() }
                }
            }
        }
        .uniConfirmationDialog(allWeeks ? "删除整门课的全部周次？" : "仅停上第 \(remove?.week ?? week) 周这一次课？",
                            isPresented:Binding(get:{ remove != nil },set:{ if !$0 { remove = nil } }),
                            titleVisibility:.visible,presenting:remove) { value in
            Button(allWeeks ? "全部删除" : "停课一次",role:.destructive) {
                do {
                    let result = try term.editing(value.course.id, onlyWeek: allWeeks ? nil : value.week, replacement: nil)
                    try saveChanges(result, reason: allWeeks ? "删除整门课前" : "单次停课前")
                }
                catch { message = error.localizedDescription }
            }
        }
        .uniAlert("未能保存课表",isPresented:Binding(get:{ message != nil },set:{ if !$0 { message = nil } })) {
            Button("知道了") {}
        } message: { Text(message ?? "") }
        .onAppear {
            guard let preferences else { return }
            look = preferences.look
            fold = preferences.fold
            launch = preferences.showOnLaunch
        }
        .task(id:phase) {
            #if DEBUG && targetEnvironment(simulator)
            if fixedSample { return }
            #endif
            guard phase == .active else { return }
            while !Task.isCancelled {
                now = Date()
                let seconds = 60 - StudyClock.calendar.component(.second,from:now)
                do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            }
        }
        .sensoryFeedback(.selection,trigger:week)
        .environment(\.timeZone,StudyClock.calendar.timeZone)
    }

    // A full-screen editor can suspend the board. Persist with the change,
    // using the account that opened the editor, before onAppear reads it again.
    private var appearance: some View {
        let settings = preferences
        return CourseAppearance(
            look:Binding(get:{ look },set:{ value in
                look = value
                if let settings { settings.look = value }
            }),
            fold:Binding(get:{ fold },set:{ value in
                fold = value
                if let settings { settings.fold = value }
            }),
            launch:Binding(get:{ launch },set:{ value in
                launch = value
                if let settings { settings.showOnLaunch = value }
            })
        )
    }

    private var header: some View {
        HStack(spacing:8) {
            Button { panel = .weeks } label: {
                HStack(spacing:5) {
                    Text("第 \(week) 周").font(.title3.bold()).monospacedDigit()
                        .foregroundStyle(UniColor.ink).lineLimit(1).minimumScaleFactor(0.78)
                    Image(systemName:"chevron.down").font(.caption.weight(.bold)).foregroundStyle(UniColor.link)
                }
                .frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale:0.97)).layoutPriority(1)
            .accessibilityLabel("第 \(week) 周").accessibilityHint("切换教学周")
            .accessibilityIdentifier("course.week")
            if typeSize.isAccessibilitySize { Spacer(minLength:4) }
            todayButton
            if !typeSize.isAccessibilitySize {
                Spacer(minLength:0)
                viewSwitcher
            }
        }
        .padding(.leading,16).padding(.trailing,14).padding(.vertical,3)
    }

    private var todayButton: some View {
        let available = (1...term.length).contains(term.week(now))
        return Button {
            let current = Date()
            now = current
            guard term.outsideTermLabel(current) == nil else { panel = .terms; return }
            dates = CourseDateSelection()
            todayRequest += 1
        } label: {
            ViewThatFits(in:.horizontal) {
                Text("今天").fixedSize()
                Image(systemName:"calendar")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(available ? UniColor.link : UniColor.tertiary)
            .padding(.horizontal,5).padding(.vertical,5)
            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.95))
        .accessibilityLabel("今天")
        .accessibilityIdentifier("course.today")
        .accessibilityHint(term.outsideTermLabel(now) == nil ? "回到今天的课表" : "今天不在这个学期，请切换学期")
        .disabled(!available)
    }

    private var viewSwitcher: some View {
        HStack(spacing:2) {
            ForEach(CourseLayout.allCases,id:\.self) { mode in
                let selected = layout == mode
                Button { chooseLayout(mode) } label: {
                    Text(mode.rawValue)
                        .font(.footnote.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(minWidth:44,minHeight:30)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius:8,style:.continuous)
                                    .fill(UniColor.surface)
                                    .shadow(color:UniColor.artInk.opacity(0.09),radius:2,y:1)
                                    .matchedGeometryEffect(id:"mode",in:viewMark)
                                    .transition(.identity)
                            }
                        }
                        .frame(minHeight:44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.96))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint("切换课表视图")
                .accessibilityIdentifier(mode == .reading ? "course.layout.reading" :
                                         mode == .week ? "course.layout.week" : "course.layout.day")
            }
        }
        .padding(.horizontal,3)
        .background {
            RoundedRectangle(cornerRadius:11,style:.continuous)
                .fill(UniColor.paper).padding(.vertical,4)
        }
        .animation(still ? nil : UniMotion.settle,value:layout)
        .sensoryFeedback(.selection,trigger:layout)
    }

    private var weekFooter: some View {
        let range = CourseWeekRange(term:term, week:week, now:now)
        return HStack(spacing:0) {
            weekStep(-1)
            Button { panel = .terms } label: {
                VStack(spacing:2) {
                    ViewThatFits(in:.horizontal) {
                        Text(range.first + " – " + range.last).fixedSize()
                        VStack(spacing:0) {
                            Text(range.first)
                            Text(range.last)
                        }
                        .lineLimit(1).minimumScaleFactor(0.74)
                    }
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(UniColor.ink)
                    if !typeSize.isAccessibilitySize && verticalSize != .compact && term.outsideTermLabel(now) == nil {
                        Text(term.name).font(.caption).foregroundStyle(UniColor.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(minHeight:44).contentShape(Rectangle())
            }
            .accessibilityLabel(range.spoken)
            .accessibilityValue(term.name)
            .accessibilityHint("切换学期与作息")
            .accessibilityIdentifier("course.week.range")
            .layoutPriority(1)
            weekStep(1)
            Spacer(minLength:2)
            Button { panel = .all } label: {
                ViewThatFits(in:.horizontal) {
                    Label("全部课程",systemImage:"list.bullet").fixedSize()
                    Image(systemName:"list.bullet")
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.jade)
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .accessibilityLabel("全部课程")
            .accessibilityIdentifier("course.catalog")
        }
        .buttonStyle(TactileButton(scale:0.96))
        .padding(.leading,4).padding(.trailing,14)
        .padding(.vertical,verticalSize == .compact ? 0 : 3)
    }

    private func weekStep(_ offset:Int) -> some View {
        let target = week + offset
        let available = (1...term.length).contains(target)
        return Button { dates.browse(week:target,now:now) } label: {
            Image(systemName:offset < 0 ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(available ? UniColor.jade : UniColor.tertiary.opacity(0.4))
                .frame(width:44,height:44).contentShape(Rectangle())
        }
        .disabled(!available)
        .accessibilityLabel(offset < 0 ? "上一周" : "下一周")
        .accessibilityIdentifier(offset < 0 ? "course.week.previous" : "course.week.next")
    }

    private var actions: some View {
        UniMenu {
            if verticalSize == .compact, let focus {
                UniMenuOption(focus.label + " · " + focus.lesson.course.name,systemImage:"clock") { selection = focus.lesson }
            }
            UniMenuOption("课表外观与启动",systemImage:"paintpalette") { panel = .appearance }
            UniMenuOption("学期与作息",systemImage:"clock") { panel = .terms }
            UniMenuOption("导入与分享课表",systemImage:"arrow.left.arrow.right") { panel = .exchange }
            UniMenuOption("历史版本",systemImage:"clock.arrow.circlepath") { panel = .history }
            UniMenuOption("生成第 \(week) 周课表图",systemImage:"photo") { panel = .artwork }.disabled(lessons.isEmpty)
            UniMenuOption("我的校历",systemImage:"calendar") { panel = .calendar }
            if library.shelf.records.contains(where:{ $0.kind == .schedule }) {
                UniMenuOption("旧版日期课程",systemImage:"calendar.badge.clock") { panel = .legacy }
            }
        } label: { UniBarGlyph(.more) }
        .accessibilityLabel("课表设置")
    }

    private var agenda: some View {
        let entries = lessons
        let day = entries.filter { $0.course.day == selectedDay }
        let next: CourseFocus? = focus.flatMap { item in
            StudyClock.day(item.lesson.start) == StudyClock.day(now) ? item : nil
        }
        return ScrollViewReader { scroll in
            VStack(spacing:0) {
                if !typeSize.isAccessibilitySize, verticalSize != .compact, day.count > 1 {
                    CourseAgendaTimeline(lessons:day, focus:next, target:agendaTarget) { lesson in
                        agendaTarget = lesson.id
                        withAnimation(still ? nil : UniMotion.transition) {
                            scroll.scrollTo("agenda." + lesson.id, anchor:.center)
                        }
                    }
                }
                agendaList(entries, focus:next)
            }
            .onChange(of:selectedDay) { _, _ in agendaTarget = nil }
            .onChange(of:week) { _, _ in agendaTarget = nil }
            .onChange(of:term.id) { _, _ in agendaTarget = nil }
            .onChange(of:todayRequest) { _, _ in
                agendaTarget = nil
                withAnimation(still ? nil : UniMotion.transition) {
                    if let next, day.contains(where: { $0.id == next.lesson.id }) {
                        scroll.scrollTo("agenda." + next.lesson.id, anchor:.center)
                    } else if let first = day.first {
                        scroll.scrollTo("agenda." + first.id, anchor:.top)
                    } else if typeSize.isAccessibilitySize {
                        scroll.scrollTo(selectedDay, anchor:.top)
                    }
                }
            }
        }
    }

    private func agendaList(_ lessons: [CampusLesson], focus: CourseFocus?) -> some View {
        UniDirectory {
            if lessons.isEmpty { empty }
            if !typeSize.isAccessibilitySize && !lessons.contains(where:{ $0.course.day == selectedDay }) {
                Section {
                    Text("这一天没有课").font(.headline)
                    Button("添加课程") { create(day:selectedDay,cellWeek:week) }
                }
            }
            ForEach(1...7,id:\.self) { day in
                let today = lessons.filter { $0.course.day == day }
                if typeSize.isAccessibilitySize || (selectedDay == day && !today.isEmpty) {
                    let date = term.monday(week).addingTimeInterval(Double(day - 1) * 86400)
                    let caption = "周" + CampusTerm.weekdays[day-1] + "   " + shortDate(date)
                    Section(caption) {
                        if today.isEmpty {
                            Button { create(day:day,cellWeek:week) } label: {
                                Label("这一天没课，添加课程",systemImage:"plus")
                                    .font(.subheadline).frame(minHeight:44)
                            }.accessibilityLabel("\(caption) 添加课程")
                        }
                        ForEach(today) { lesson in
                            agendaLesson(lesson, focus:focus).id("agenda." + lesson.id)
                        }
                        if !today.isEmpty {
                            Button { create(day:day,cellWeek:week) } label: {
                                Label("这一天加课",systemImage:"plus").frame(minHeight:44)
                            }.accessibilityLabel("\(caption) 添加课程")
                        }
                        if typeSize.isAccessibilitySize {
                            Button { diaryDay = CourseDiaryDay(date:date) } label: {
                                Label("查看当天日程",systemImage:"calendar").frame(minHeight:44)
                            }.accessibilityLabel("\(caption) 查看日程")
                        }
                    }.id(day)
                }
            }
            if !typeSize.isAccessibilitySize {
                let date = term.monday(week).addingTimeInterval(Double(selectedDay-1)*86400)
                let events = library.shelf.records.filter {
                    [.calendar,.countdown,.jobs].contains($0.kind) && ($0.kind != .jobs || $0.stage != "已结束") &&
                    AgendaTiming.covers(date,from:$0.date,to:$0.date.addingTimeInterval(Double($0.minutes)*60))
                }.sorted { $0.date < $1.date }
                Section("本机安排") {
                    ForEach(events) { row in
                        let end = row.date.addingTimeInterval(Double(row.minutes)*60)
                        Button { diaryRecord = row } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Text(row.title).font(.body.weight(.medium))
                                Text(AgendaTiming.continuation(on:date,from:row.date,to:end) ??
                                     ActivityTime.range(ActivityTime.iso(row.date),ActivityTime.iso(end)))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Button { diaryDay = CourseDiaryDay(date:date) } label: {
                        Label("查看当天日程",systemImage:"calendar").frame(minHeight:44)
                    }
                }
                if !library.guest { CampusDiarySection(day:date,fromTimetable:true) }
            }
            if library.guest { guestNote }
        }
    }

    private func agendaLesson(_ lesson: CampusLesson, focus: CourseFocus?) -> some View {
        let selected = lesson.id == agendaTarget
        let status = lesson.id == focus?.lesson.id ? focus : nil
        return Button { selection = lesson } label: {
            VStack(alignment:.leading,spacing:0) {
                if let status {
                    Label(status.active ? status.label + " · " + status.clockNote : status.label,
                          systemImage:status.active ? "clock.fill" : "clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal:false,vertical:true)
                        .padding(.leading,16)
                }
                CourseRow(course:lesson.course,caption:lesson.clock,look:look)
            }
            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius:13,style:.continuous)
                        .fill(UniColor.ink.opacity(0.055)).padding(-6)
                        .transition(.opacity)
                }
            }
        }
        .buttonStyle(TactileButton(scale:0.99))
        .animation(still ? nil : UniMotion.change, value:selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("course.agenda.\(lesson.course.id)")
    }

    private var empty: some View {
        VStack(spacing:10) {
            Text(term.courses.isEmpty ? "这学期，上什么课？" : "这一周没有课程").font(.headline)
            Text(weekly ? "点空白节次添加，或从教务表批量导入。" : "点右上角加号添加，或从教务表批量导入。")
                .font(.footnote).foregroundStyle(.secondary)
            Button("导入课表") { panel = .exchange }.buttonStyle(UniAction(primary:true))
        }.padding(.vertical,18).frame(maxWidth:.infinity)
    }
    private var guestNote: some View {
        Text("访客课表保存在本机，其他访客也可以查看。").font(.footnote).foregroundStyle(.secondary).padding()
    }

    private func shortDate(_ date:Date) -> String {
        let cal = StudyClock.calendar
        return "\(cal.component(.month,from:date)).\(cal.component(.day,from:date))"
    }

    private func create(day:Int? = nil,period:Int = 1,cellWeek:Int? = nil) {
        let value = CampusCourse(day:day ?? selectedDay,first:period,
                                 last:min(period+1,term.hours.count), color:term.courses.count%8,
                                 weeks:term.initialWeeks(at:cellWeek ?? week,fromCell:cellWeek != nil))
        editing = .init(course:value,original:nil,week:nil,cellWeek:cellWeek)
    }

    private func continueLessonAction() {
        guard let (lesson, action) = lessonAction else { return }
        lessonAction = nil
        switch action {
        case .move, .modify:
            var value = lesson.course
            if action == .move { value.weeks = [lesson.week] }
            editing = CourseEditRequest(course:value,original:value.id,week:action == .move ? lesson.week : nil)
        case .drop, .remove:
            allWeeks = action == .remove
            remove = lesson
        }
    }

    private func save(_ updated:CampusTerm) throws {
        let reason = updated.courses.count > term.courses.count ? "添加或调课前" : "编辑课程前"
        try saveChanges(updated, reason: reason)
    }

    private func saveChanges(_ updated: CampusTerm, reason: String) throws {
        var latest = book
        try latest.save(updated)
        guard library.saveTimetable(latest, previous: book, reason: reason) else {
            throw ToolIssue(library.error ?? "课表保存失败")
        }
    }

}

/// The strip changes the reading position. Only the timetable may mark a class in progress.
private struct CourseAgendaTimeline: View {
    let lessons: [CampusLesson]
    let focus: CourseFocus?
    let target: String?
    let choose: (CampusLesson) -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo:.footnote) private var minimum: CGFloat = 64
    @Namespace private var marker

    private var position: String? {
        if let target, lessons.contains(where: { $0.id == target }) { return target }
        if let focus, lessons.contains(where: { $0.id == focus.lesson.id }) { return focus.lesson.id }
        return nil
    }

    var body: some View {
        let spot = position
        GeometryReader { size in
            let width = max(minimum, size.size.width / CGFloat(max(1, lessons.count)))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators:false) {
                    HStack(spacing:0) {
                        ForEach(lessons) { lesson in
                            time(lesson, width:width, selected:lesson.id == spot)
                                .id("time." + lesson.id)
                        }
                    }
                    .animation(still ? nil : UniMotion.settle, value:spot)
                }
                .scrollBounceBehavior(.basedOnSize, axes:.horizontal)
                .onAppear {
                    if let spot { proxy.scrollTo("time." + spot, anchor:.center) }
                }
                .onChange(of:spot) { _, updated in
                    guard let updated else { return }
                    withAnimation(still ? nil : UniMotion.change) {
                        proxy.scrollTo("time." + updated, anchor:.center)
                    }
                }
            }
        }
        .frame(height:max(46,minimum * 0.65))
        .padding(.horizontal,14)
        .accessibilityElement(children:.contain)
        .accessibilityLabel("按上课时间定位")
    }

    private func time(_ lesson: CampusLesson, width: CGFloat, selected: Bool) -> some View {
        let status = lesson.id == focus?.lesson.id ? focus : nil
        let active = status?.active == true
        let start = String(lesson.clock.prefix(5))
        return Button { choose(lesson) } label: {
            VStack(spacing:4) {
                Text(start)
                    .font(.footnote.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(selected ? UniColor.actionInk : UniColor.inkSoft)
                    .padding(.horizontal,9).padding(.vertical,3)
                    .background {
                        if selected {
                            Capsule().fill(UniColor.actionFill)
                                .matchedGeometryEffect(id:"time",in:marker)
                                .transition(.identity)
                        }
                    }
                HStack(spacing:4) {
                    Rectangle().fill(UniColor.mist).frame(height:1.5)
                        .opacity(lesson.id == lessons.first?.id ? 0 : 1)
                    Circle()
                        .fill(active ? UniInsetAccent.peach.bright : selected ? UniColor.actionFill : UniColor.tertiary)
                        .frame(width:8,height:8)
                        .scaleEffect(active || selected ? 1 : 0.65)
                    Rectangle().fill(UniColor.mist).frame(height:1.5)
                        .opacity(lesson.id == lessons.last?.id ? 0 : 1)
                }
            }
            .frame(width:width)
            .frame(minHeight:44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.96))
        .accessibilityLabel(start + "，" + lesson.course.name)
        .accessibilityValue(status?.label ?? "")
        .accessibilityHint("在当天日程中定位这节课")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("course.timeline.\(lesson.course.id)")
    }
}
