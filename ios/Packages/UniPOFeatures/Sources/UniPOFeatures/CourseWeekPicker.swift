import SwiftUI
import UniPOCore
import UniPOUI

/// One selectable row per campus week. Browsing a different week must not
/// move the marker for today or the semester progress.
struct CourseWeekPicker: View {
    let term: CampusTerm
    let week: Int
    let now: Date
    let select: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size

    private struct Day: Identifiable {
        let id: Int
        let number: Int
        let month: Int
        let today: Bool
        let scheduled: Bool
    }

    private struct Week: Identifiable {
        let choice: CourseWeekOption
        let days: [Day]
        let count: Int
        var id: Int { choice.id }
        var workload: String { count == 0 ? "无课" : "\(count) 次课" }
    }

    private func calendarWeeks() -> [Week] {
        let choices = CourseWeekOption.choices(for:term,selected:week,now:now)
        var counts = [Int:[Int:Int]]()
        for course in term.courses {
            for index in course.weeks { counts[index,default:[:]][course.day,default:0] += 1 }
        }
        let calendar = StudyClock.calendar
        let first = term.monday(1)
        let weekday = StudyClock.weekday(now)+1
        return choices.map { choice in
            let slots = counts[choice.id] ?? [:]
            let days = (1...7).map { index in
                let day = (choice.id-1)*7 + index-1
                let date = first.addingTimeInterval(Double(day)*86400)
                return Day(id:index,number:calendar.component(.day,from:date),month:calendar.component(.month,from:date),
                           today:choice.current && index == weekday,scheduled:slots[index] != nil)
            }
            return Week(choice:choice,days:days,count:slots.values.reduce(0,+))
        }
    }

    var body: some View {
        let weeks = calendarWeeks()
        let range = CourseWeekRange(term:term,week:week,now:now)
        return NavigationStack {
            GeometryReader { bounds in
                let calendar = size < .xxLarge && bounds.size.width >= 350
                let pinned = !size.isAccessibilitySize && bounds.size.height > 430
                VStack(spacing:0) {
                    if pinned { heading(range) }
                    if calendar { columns }
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing:0) {
                                if !pinned { heading(range) }
                                ForEach(weeks) { entry in
                                    choice(entry,calendar:calendar).id(entry.id)
                                }
                            }
                            .padding(.bottom,18)
                        }
                        .accessibilityIdentifier("course.week.list")
                        .onAppear { proxy.scrollTo(week,anchor:.center) }
                    }
                }
                .frame(maxWidth:720).frame(maxWidth:.infinity)
            }
            .background(UniColor.surface.ignoresSafeArea())
            .navigationTitle("选择教学周").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                if let current = weeks.first(where:{ $0.choice.current }) {
                    UniTopItem(placement:.confirmationAction) { Button("本周") { select(current.id) } }
                }
            }
        }.tint(UniColor.jade)
    }

    private func heading(_ range: CourseWeekRange) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(term.name).font(.title3.bold()).foregroundStyle(UniColor.ink).accessibilityAddTraits(.isHeader)
            Text("第 \(week) 周 · \(range.spoken)").font(.subheadline).foregroundStyle(UniColor.secondary)
            semesterProgress.padding(.top,7)
        }
        .fixedSize(horizontal:false,vertical:true)
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.horizontal,20).padding(.top,12).padding(.bottom,18)
    }

    private var semesterProgress: some View {
        let current = term.week(now)
        let label = term.outsideTermLabel(now) ?? "本周 \(current) / \(term.length)"
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8))
                                             : AnyLayout(HStackLayout(spacing:12))
        return layout {
            HStack(spacing:3) {
                ForEach(0..<max(0,term.length),id:\.self) { index in
                    let number = index+1
                    Capsule()
                        .fill(number == current ? UniColor.jade : number < current ? UniColor.jade.opacity(0.48) : UniColor.mist)
                        .frame(maxWidth:.infinity).frame(height:number == current ? 9 : 5)
                }
            }.accessibilityHidden(true)
            Text(label).font(.footnote.weight(.semibold)).monospacedDigit()
                .foregroundStyle(UniColor.jade).fixedSize(horizontal:false,vertical:true)
                .layoutPriority(1)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("学期进度")
        .accessibilityValue(term.outsideTermLabel(now) ?? "本周是第 \(current) 周，共 \(term.length) 周")
    }

    private var columns: some View {
        HStack(spacing:0) {
            Text("周次").frame(width:51)
            ForEach(CampusTerm.weekdays,id:\.self) { label in
                Text(label).frame(maxWidth:.infinity)
            }
            Text("课次").frame(width:44)
        }
        .font(.footnote.weight(.medium)).foregroundStyle(UniColor.secondary)
        .padding(.horizontal,12).padding(.vertical,9)
        .background(UniColor.paper.opacity(0.76))
        .accessibilityHidden(true)
    }

    private func choice(_ entry: Week, calendar: Bool) -> some View {
        let selected = entry.choice.selected
        let shape = RoundedRectangle(cornerRadius:12,style:.continuous)
        return Button { select(entry.id) } label: {
            Group {
                if calendar { dates(entry) }
                else { rangeRow(entry) }
            }
            .padding(.horizontal,5)
            .frame(maxWidth:.infinity,minHeight:52)
            .background(selected ? UniColor.jade.opacity(0.11) : Color.clear,in:shape)
            .overlay(alignment:.leading) {
                if selected {
                    Capsule().fill(UniColor.jade).frame(width:3,height:24).padding(.leading,2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.985))
        .padding(.horizontal,7)
        .overlay(alignment:.bottom) {
            if !selected {
                Rectangle().fill(UniColor.mist.opacity(0.7)).frame(height:0.5).padding(.horizontal,20)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel("第 \(entry.id) 周" + (entry.choice.current ? "，本周" : ""))
        .accessibilityValue("\(entry.choice.monday) 至 \(entry.choice.sunday)，\(entry.workload)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("course.week.choice.\(entry.id)")
    }

    private func dates(_ entry: Week) -> some View {
        let selected = entry.choice.selected
        return HStack(spacing:0) {
            VStack(spacing:2) {
                Text(String(entry.id)).font(.system(.headline,design:.rounded,weight:.bold))
                    .foregroundStyle(selected ? UniColor.jade : UniColor.ink)
                Text(entry.choice.start).font(.caption2.weight(.medium)).foregroundStyle(UniColor.secondary)
            }
            .frame(width:51)
            ForEach(entry.days) { day in calendarDay(day) }
            Text(entry.count == 0 ? "无课" : String(entry.count))
                .font(entry.count == 0 ? .caption : .subheadline.weight(.semibold))
                .foregroundStyle(entry.count == 0 ? UniColor.tertiary : selected ? UniColor.jade : UniColor.secondary)
                .frame(width:44)
        }
        .monospacedDigit().padding(.vertical,7)
    }

    private func calendarDay(_ day: Day) -> some View {
        let startsMonth = day.number == 1 && day.id != 1 && !day.today
        let date = startsMonth ? "\(day.month)/1" : String(day.number)
        return Text(date)
            .font(startsMonth ? .caption.weight(.medium) : .subheadline.weight(day.scheduled || day.today ? .semibold : .regular))
            .foregroundStyle(day.today ? Color.white : day.scheduled ? UniColor.ink : UniColor.tertiary)
            .lineLimit(1).minimumScaleFactor(0.88)
            .frame(minWidth:28,minHeight:28)
            .background(day.today ? UniColor.jadeFill : Color.clear,in:Circle())
            .frame(maxWidth:.infinity)
    }

    /// Calendar columns would squeeze dates at accessibility sizes. Keep
    /// both endpoints, the actual workload and separate current/selected cues.
    private func rangeRow(_ entry: Week) -> some View {
        let range = CourseWeekRange(term:term,week:entry.id,now:now)
        return VStack(alignment:.leading,spacing:5) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) {
                    rangeTitle(entry)
                    Spacer(minLength:0)
                    Text(entry.workload).font(.subheadline).fixedSize()
                }
                VStack(alignment:.leading,spacing:4) {
                    rangeTitle(entry)
                    Text(entry.workload).font(.subheadline)
                }
            }
            Text("\(range.first) – \(range.last)").font(.footnote).foregroundStyle(UniColor.secondary)
                .monospacedDigit().fixedSize(horizontal:false,vertical:true)
        }
        .foregroundStyle(UniColor.ink).frame(maxWidth:.infinity,alignment:.leading)
        .padding(.horizontal,10).padding(.vertical,12)
    }

    private func rangeTitle(_ entry: Week) -> some View {
        HStack(spacing:8) {
            Text("第 \(entry.id) 周").font(.headline)
            if entry.choice.current {
                Text("本周").font(.footnote.weight(.semibold)).foregroundStyle(UniColor.jade)
            }
            if entry.choice.selected {
                Image(systemName:"checkmark").font(.footnote.bold()).foregroundStyle(UniColor.jade)
            }
        }
    }
}
