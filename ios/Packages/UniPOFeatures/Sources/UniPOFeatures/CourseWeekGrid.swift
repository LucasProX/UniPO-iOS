import SwiftUI
import UniPOCore
import UniPOUI

struct CourseWeekGrid: View {
    static let readingRail: CGFloat = 47
    let term: CampusTerm
    let week: Int
    let width: CGFloat
    let height: CGFloat
    let showDetails: Bool
    var look:CourseLook = .sky
    var fold = false
    var now = Date()
    var focus:CourseFocus? = nil
    var reading: CourseWindow? = nil
    var rowPlan: CourseRowPlan? = nil
    var nameSize: CGFloat = 15
    var add: (Int,Int) -> Void = { _,_ in }
    var select: (CampusLesson) -> Void = { _ in }
    var showDay: (Int) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme

    private var bar: CGFloat { reading == nil ? (showDetails ? CGFloat(CourseArtwork.rail) : 36) : Self.readingRail }
    private var head: CGFloat { reading == nil ? (showDetails ? 60 : 49) : 0 }
    private var total: CGFloat { top(Double(term.hours.count)) + head }
    private func top(_ row: Double) -> CGFloat {
        if let rowPlan { return CGFloat(rowPlan.offset(at: row)) }
        return height * CGFloat(row)
    }
    private func step(_ index: Int) -> CGFloat {
        top(Double(index + 1)) - top(Double(index))
    }

    var body: some View {
        Group {
            if width > 0 { grid(width) }
            else { GeometryReader { frame in grid(frame.size.width) } }
        }.frame(height:total)
    }

    private func grid(_ available:CGFloat) -> some View {
        let count = term.dayCount(week:week,fold:fold,now:now)
        let days = reading?.days ?? (1..<(count+1))
        let column = max(1,(available - bar) / CGFloat(days.count))
        let monday = term.monday(week)
        let courses = term.lessons(week:week).filter{ days.contains($0.course.day) }
        let today = StudyClock.weekday(now) + 1
        return ZStack(alignment:.topLeading) {
            HStack(alignment:.top,spacing:0) {
                tickLabels(monday)
                ForEach(days,id:\.self) { number in
                    let date = monday.addingTimeInterval(Double(number-1)*86400)
                    dayColumn(number,date:date,courses:courses).frame(width:column)
                }
            }
            ForEach(courses) { lesson in
                let gutter:CGFloat = reading == nil ? (showDetails ? 1.5 : 1) : 2.5
                let distance = CGFloat(lesson.course.day-days.lowerBound)
                lessonCell(lesson,width:column-gutter*2)
                    .offset(x:bar + distance*column + gutter,
                            y:head + top(Double(lesson.course.first-1)) + gutter)
            }
            if !showDetails, days.contains(today), term.week(now) == week, let at = term.currentRow(now) {
                let occupied = courses.contains {
                    $0.course.day == today && Double($0.course.first - 1) <= at && at < Double($0.course.last)
                }
                // Keep the current-time marker visible, without striking out a
                // room number midway through a double period.
                Capsule().fill(occupied ? Color.clear : UniColor.jade).frame(width:column,height:1.5)
                    .overlay(alignment:.leading) {
                        Circle().fill(UniColor.jadeFill).frame(width:7,height:7)
                            .overlay(Circle().stroke(UniColor.surface,lineWidth:1.25)).offset(x:-3.5)
                    }
                    .offset(x:bar + column * CGFloat(today - days.lowerBound),y:head + top(at))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.frame(width:available,height:total,alignment:.topLeading)
    }

    private func tickLabels(_ monday:Date) -> some View {
        VStack(spacing:0) {
            if reading == nil {
                Text(showDetails ? "节次" : "\(StudyClock.calendar.component(.month,from:monday))月")
                    .font(.system(size:showDetails ? 14 : 11,weight:.semibold)).frame(height:head)
            }
            ForEach(Array(term.hours.enumerated()),id:\.offset) { i,range in
                VStack(spacing:2) {
                    Text("\(i+1)").font(.system(size:showDetails ? 16 : 13,weight:.semibold))
                        .foregroundStyle(showDetails ? UniColor.secondary : UniColor.inkSoft)
                    Text(range.start)
                    Text(range.end)
                }
                .font(.system(size:showDetails ? 13 : reading == nil ? 10 : 11)).monospacedDigit()
                .foregroundStyle(showDetails ? UniColor.secondary : UniColor.tertiary).frame(height:step(i))
                .accessibilityElement(children:.ignore)
                .accessibilityLabel("第 \(i+1) 节，\(range.start) 至 \(range.end)")
            }
        }.frame(width:bar)
    }

    private func dayColumn(_ number:Int, date:Date, courses:[CampusLesson]) -> some View {
        let highlight = !showDetails && StudyClock.day(date) == StudyClock.day(now)
        return VStack(spacing:0) {
            if showDetails {
                // Keep artwork independent of the render date. "Today" would be
                // ambiguous the next day and a saved week can cross a month.
                VStack(spacing:3) {
                    Text("周" + CampusTerm.weekdays[number - 1]).uniFont(14, weight:.medium)
                        .foregroundStyle(.secondary)
                    let calendar = StudyClock.calendar
                    Text("\(calendar.component(.month,from:date)).\(calendar.component(.day,from:date))")
                        .uniFont(17, weight:.bold).monospacedDigit()
                }
                .frame(height:head).frame(maxWidth:.infinity)
            } else if reading == nil {
                let day = StudyClock.calendar.component(.day,from:date)
                let boundary = day == 1 && number > 1
                let label = boundary ? "\(StudyClock.calendar.component(.month,from:date))/1" : "\(day)"
                Button { showDay(number) } label: {
                    VStack(spacing:1) {
                        Text(highlight ? "今" : CampusTerm.weekdays[number-1])
                            .foregroundStyle(highlight ? UniColor.jade : UniColor.secondary)
                        Text(label)
                            .font(.system(size:boundary ? 12 : 14,weight:.semibold))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
                            .frame(width:26,height:26)
                            .foregroundStyle(highlight ? Color.white : UniColor.ink)
                            .background(highlight ? UniColor.jadeFill : Color.clear,in:Circle())
                    }
                    .font(.system(size:12)).frame(height:head).frame(maxWidth:.infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.96))
                .accessibilityLabel("周\(CampusTerm.weekdays[number-1])，\(StudyClock.day(date))")
                .accessibilityHint("查看这一天的课程")
            }
            ForEach(1...term.hours.count,id:\.self) { n in
                let occupied = courses.contains { lesson in
                    lesson.course.day == number && lesson.course.first <= n && lesson.course.last >= n
                }
                Rectangle().fill(highlight ? UniColor.jade.opacity(0.04) : .clear)
                    .frame(height:step(n - 1)).overlay(alignment:.top) {
                        if showDetails { Divider().opacity(0.5) }
                        else { UniColor.mist.frame(height:0.5) }
                    }
                    .contentShape(Rectangle()).onTapGesture { if !occupied { add(number,n) } }
                    .accessibilityElement().accessibilityAddTraits(.isButton)
                    .accessibilityLabel("周\(CampusTerm.weekdays[number-1])第 \(n) 节添加课程")
                    .accessibilityAction { if !occupied { add(number,n) } }
                    .accessibilityHidden(occupied)
            }
        }
    }

    private func lessonCell(_ lesson:CampusLesson, width:CGFloat) -> some View {
        let course = lesson.course
        let tone = look.tones[course.color]
        let chosen = focus?.lesson.id == lesson.id
        let live = chosen && focus?.active == true
        let roomy = reading != nil || showDetails
        let length = top(Double(course.last)) - top(Double(course.first - 1)) - (reading == nil ? (showDetails ? 3 : 2) : 5)
        let overview = CourseOverviewCell(width:Double(width))
        let inset:CGFloat = roomy ? 6 : CGFloat(overview.inset)
        let padding:CGFloat = course.first == course.last ? 4 : (roomy ? 8 : 5)
        let usable = width - 2 * inset - 1
        let letter:CGFloat = showDetails ? CGFloat(CourseArtwork.letter) : roomy ? nameSize : CGFloat(overview.letter)
        let columns = CourseWindow.columns(width:Double(usable),letter:Double(letter))
        let location = !course.place.isEmpty && (course.last > course.first || roomy)
        let available = length - padding * 2
        let caption = location ? letter * 1.25 + 3 : 0
        let hint = roomy && !showDetails && chosen && course.last > course.first
        let candidate = CourseWindow.heading(course.name,columns:columns,maxLines:3)
        let target = course.name.count > 2 * columns || candidate.filter({ $0 == "\n" }).count >= 2 ? 3 : 2
        let locationLines = (course.last > course.first || showDetails) &&
            (course.place.count > columns || course.place.contains("\n")) &&
            available >= CGFloat(target) * letter * 1.3 + caption * 2 ? 2 : 1
        let free = available - caption * CGFloat(locationLines)
        let showHint = hint && free >= letter * (CGFloat(target) * 1.3 + 1.25)
        let limit = max(1,Int((free - (showHint ? letter*1.25 : 0)) / (letter*1.3)))
        let title = heading(course.name,columns:columns,limit:limit)
        let shape = RoundedRectangle(cornerRadius:roomy ? 11 : 8,style:.continuous)
        return VStack(alignment:.leading,spacing:3) {
            Text(title).font(.system(size:letter,weight:.semibold)).lineLimit(limit)
            if location {
                if reading != nil && course.last > course.first && !showHint &&
                    free >= CGFloat(target)*letter*1.3 + 8 {
                    Spacer(minLength:0)
                }
                Text(course.place).font(.system(size:max(11,letter-2))).lineLimit(locationLines)
                    .foregroundStyle(live ? Color.white : UniColor.secondary)
            }
            if showHint {
                Spacer(minLength:0)
                Text(live ? (focus?.label ?? "上课中") : "下一节").font(.caption2.bold()).lineLimit(1)
            }
        }
        .padding(.horizontal,inset).padding(.vertical,padding)
        .frame(width:max(1,width),height:length,alignment:.topLeading)
        .foregroundStyle(live ? Color.white : UniColor.inkSoft)
        .background(live ? tone.ink : tone.background(scheme), in: shape)
        .overlay(alignment: roomy ? .leading : .top) {
            if !live {
                // The seven-day overview has as little as 1.25 pt of horizontal
                // inset. Move the mark above the text instead of losing a column.
                if roomy {
                    Capsule().fill(tone.edge(scheme)).frame(width: 2.5).padding(.vertical, 9)
                } else {
                    Capsule().fill(tone.edge(scheme)).frame(height: 1.5).padding(.horizontal, 7)
                }
            }
        }
        .overlay(shape.strokeBorder(chosen && !live ? tone.edge(scheme) : .clear, lineWidth: 1.25))
        .clipped().contentShape(Rectangle()).onTapGesture { select(lesson) }
        .accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("course.grid.\(week).\(course.id)")
        .accessibilityLabel("周\(CampusTerm.weekdays[course.day-1]) \(lesson.clock) \(course.name) \(course.place) \(course.teacher)")
        .accessibilityAction { select(lesson) }
    }

    private func heading(_ name:String,columns:Int,limit:Int) -> String {
        let original = CourseWindow.heading(name,columns:columns,maxLines:limit)
        // Prefer a conjunction over a mid-word break when both halves fit
        // intact. Never reflow an explicit break or a shared timetable image.
        guard reading != nil, !showDetails, limit >= 2, !name.contains("\n"),
              original.contains("\n"), let joint = name.firstIndex(of:"与") else { return original }
        let subject = name[..<joint]
        let rest = name[joint...]
        guard subject.count >= 3, rest.count >= 3, subject.count <= columns, rest.count <= columns else {
            return original
        }
        return String(subject) + "\n" + String(rest)
    }
}

struct CourseRow: View {
    let course: CampusCourse
    let caption: String
    let look: CourseLook
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:5) {
                Text(course.name).font(.headline).fixedSize(horizontal:false,vertical:true)
                ViewThatFits(in:.horizontal) {
                    Text([caption,course.place].filter { !$0.isEmpty }.joined(separator:"  ·  "))
                        .fixedSize(horizontal:true,vertical:true)
                    VStack(alignment:.leading,spacing:3) {
                        if !caption.isEmpty { Text(caption) }
                        if !course.place.isEmpty { Text(course.place) }
                    }.fixedSize(horizontal:false,vertical:true)
                }
                .font(.subheadline).foregroundStyle(UniColor.secondary)
            }
            .padding(.leading,16)
            .overlay(alignment:.leading) {
                Capsule().fill(look.tones[course.color].edge(scheme)).frame(width:3).padding(.vertical,2)
                    .accessibilityHidden(true)
            }
            Spacer(minLength:0)
            Image(systemName:"chevron.forward").foregroundStyle(.tertiary).font(.caption)
        }.padding(.vertical,5).contentShape(Rectangle())
    }
}
