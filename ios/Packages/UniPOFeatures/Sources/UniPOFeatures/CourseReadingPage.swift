import SwiftUI
import UniPOCore
import UniPOUI

enum CourseLayout: String, CaseIterable { case reading = "宽栏", week = "全周", day = "日程" }

struct CourseReadingPage: View {
    let term: CampusTerm
    let week: Int
    let now: Date
    let fold: Bool
    let look: CourseLook
    let focus: CourseFocus?
    let guest: Bool
    @Binding var layout: CourseLayout
    @Binding var day: Int
    let add: (Int,Int) -> Void
    let select: (CampusLesson) -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.verticalSizeClass) private var verticalSize
    @ScaledMetric(relativeTo:.subheadline) private var nameSize: CGFloat = 15

    var body: some View {
        GeometryReader { frame in
            let days = term.dayCount(week:week,fold:fold,now:now)
            let selected = min(day,days)
            let range = CourseWindow(days:days,selected:selected,width:Double(frame.size.width),
                                     letter:Double(nameSize),wholeWeek:layout == .week)
            let lessons = term.lessons(week:week)
            let height: CGFloat = layout == .week ? 54 : max(58, nameSize * 2.65 + 18)
            let plan = layout == .week
                ? CourseRowPlan.overview(periods:term.hours.count, width:Double(frame.size.width),
                                         days:days, courses:lessons.map(\.course))
                : CourseRowPlan(periods:term.hours.count, base:Double(height), letter:Double(nameSize),
                                width:Double(frame.size.width), window:range, courses:lessons.map(\.course))
            let pinDates = frame.size.height >= 235
            VStack(spacing:0) {
                if layout == .reading && pinDates {
                    dates(lessons, days:days, selected:selected, range:range)
                }
                ScrollView {
                    if layout == .reading && !pinDates {
                        dates(lessons, days:days, selected:selected, range:range)
                    }
                    CourseWeekGrid(term:term,week:week,width:0,height:height,showDetails:false,
                                   look:look,fold:fold,now:now,focus:focus,
                                   reading:layout == .reading ? range : nil,
                                   rowPlan:plan,nameSize:nameSize,add:add,select:select,
                                   showDay:{ number in day = number; layout = .day })
                        .padding(.horizontal,6)
                        .animation(still ? nil : UniMotion.change,value:range.first)
                    if guest {
                        Text("访客课表保存在本机，其他访客也可以查看。")
                            .font(.footnote).foregroundStyle(.secondary).padding()
                    }
                }
                if verticalSize != .compact, let focus,
                   range.shows(focus,term:term,week:week,selected:selected,wholeWeek:layout == .week,now:now) {
                    NextCourseRow(focus:focus) { select(focus.lesson) }
                }
            }
        }
    }

    private func dates(_ lessons:[CampusLesson],days:Int,selected:Int,range:CourseWindow) -> some View {
        VStack(spacing:0) {
            CourseDayRail(term:term,week:week,now:now,lessons:lessons,days:days,selected:selected,range:range) { number in
                withAnimation(still ? nil : UniMotion.transition) {
                    if selected == number { layout = .day }
                    day = number
                }
            }
            dayHeadings(lessons,range:range,selected:selected)
        }
    }

    private func dayHeadings(_ lessons:[CampusLesson],range:CourseWindow,selected:Int) -> some View {
        // Use the same fixed time rail and equal column widths as the grid.
        // The last column must never inherit a preceding label's spare width.
        let columns = [GridItem(.fixed(CourseWeekGrid.readingRail),spacing:0)] +
            Array(repeating:GridItem(.flexible(minimum:0),spacing:0),count:range.count)
        return LazyVGrid(columns:columns,spacing:0) {
            Text("节次").font(.caption).foregroundStyle(UniColor.tertiary)
            ForEach(range.days,id:\.self) { number in
                let count = lessons.filter{ $0.course.day == number }.count
                dayHeading(number,count:count,range:range,selected:selected)
            }
        }
        .padding(.horizontal,6)
    }

    private func dayHeading(_ number:Int,count:Int,range:CourseWindow,selected:Int) -> some View {
        let date = term.monday(week).addingTimeInterval(Double(number-1)*86400)
        let title = range.dayTitle(number,term:term,week:week,now:now)
        let total = count == 0 ? "无课" : "\(count)门"
        let name = Text(title).font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(selected == number ? UniColor.jade : UniColor.inkSoft)
        let amount = Text(total).font(.caption).foregroundStyle(UniColor.tertiary)
        return Button {
            day = number
            withAnimation(still ? nil : UniMotion.change) { layout = .day }
        } label: {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:6) { name; amount }.fixedSize()
                VStack(spacing:2) { name; amount }.fixedSize(horizontal:false,vertical:true)
            }
            .padding(.horizontal,4)
            .frame(minWidth:0,maxWidth:.infinity,minHeight:44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.97))
        .accessibilityIdentifier("courses.reading.day.\(number)")
        .accessibilityLabel("周\(CampusTerm.weekdays[number-1])，\(StudyClock.day(date))，\(total)")
        .accessibilityHint("查看这一天的课程")
    }
}

/// The light band marks the visible days, the solid circle the focused date.
/// A separate outline keeps today recognizable when browsing another day.
struct CourseDayRail: View {
    let term: CampusTerm
    let week: Int
    let now: Date
    let lessons: [CampusLesson]
    let days: Int
    let selected: Int
    let range: CourseWindow?
    let choose: (Int) -> Void
    @ScaledMetric(relativeTo:.callout) private var diameter: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var still
    // ViewThatFits measures two live candidates. Keep their moving dates independent.
    @Namespace private var wideDate
    @Namespace private var compactDate

    var body: some View {
        let monday = term.monday(week)
        ViewThatFits(in:.horizontal) {
            HStack(spacing:0) {
                Text("\(StudyClock.calendar.component(.month,from:monday))月")
                    .font(.footnote.weight(.semibold)).foregroundStyle(UniColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.76)
                    .frame(width:CourseWeekGrid.readingRail)
                daysRow(monday,mark:wideDate).frame(minWidth: CGFloat(days * 44))
            }
            daysRow(monday,mark:compactDate)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal,6).padding(.top,7)
    }

    private func daysRow(_ monday: Date, mark:Namespace.ID) -> some View {
        HStack(spacing:0) {
            ForEach(1...days,id:\.self) { number in
                let date = monday.addingTimeInterval(Double(number-1)*86400)
                dayButton(number,date:date,mark:mark)
            }
        }
        .background {
            if let range, range.count < days {
                GeometryReader { frame in
                    let slot = frame.size.width / CGFloat(days)
                    RoundedRectangle(cornerRadius:13,style:.continuous)
                        .fill(UniColor.ink.opacity(0.055))
                        .frame(width:slot*CGFloat(range.count))
                        .offset(x:slot*CGFloat(range.first-1))
                        .animation(still ? nil : UniMotion.change,value:range.first)
                }
            }
        }
        .animation(still ? nil : UniMotion.settle,value:selected)
    }

    private func dayButton(_ number:Int,date:Date,mark:Namespace.ID) -> some View {
        let today = StudyClock.day(date) == StudyClock.day(now)
        let current = number == selected
        let inside = range?.days.contains(number) == true
        let busy = lessons.contains{ $0.course.day == number }
        let day = StudyClock.calendar.component(.day,from:date)
        let boundary = day == 1 && number > 1
        let value = boundary ? "\(StudyClock.calendar.component(.month,from:date))/1" : "\(day)"
        let tone = inside || current || today ? UniColor.ink : UniColor.secondary
        let size = min(35,diameter)
        return Button { choose(number) } label: {
            VStack(spacing:1) {
                Text(today ? "今天" : CampusTerm.weekdays[number-1])
                    .font(.caption.weight(today ? .semibold : .medium))
                    .foregroundStyle(tone)
                Text(value)
                    .font(boundary ? .footnote.weight(.semibold) : .callout.weight(.semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.70)
                    .foregroundStyle(current ? UniColor.actionInk : UniColor.ink)
                    .frame(width:size,height:size)
                    .background {
                        if current {
                            Circle().fill(UniColor.actionFill)
                                .matchedGeometryEffect(id:"selection",in:mark)
                                .transition(.identity)
                        }
                    }
                    .overlay {
                        if today && !current {
                            Circle().strokeBorder(UniColor.inkSoft,lineWidth:1)
                        }
                    }
                Circle().fill(tone).frame(width:3,height:3).opacity(busy ? 1 : 0)
            }
            .padding(.vertical,4)
            .frame(minWidth:0,maxWidth:.infinity,minHeight:44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.95))
        .accessibilityLabel("\(today ? "今天，" : "")周\(CampusTerm.weekdays[number-1])，\(StudyClock.day(date))，\(busy ? "有课" : "无课")")
        .accessibilityIdentifier("course.rail.day.\(number)")
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityHint(current && range != nil ? "查看当天日程" : current ? "返回宽栏课表" : "选择这一天")
    }
}
