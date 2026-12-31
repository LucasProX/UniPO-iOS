import Foundation
import XCTest
@testable import UniPOCore

final class CourseFocusTests: XCTestCase {
    private let term = CampusTerm(name:"冬",start:"2026-12-28",length:3,courses:[
        CampusCourse(name:"高等数学",place:"中楼",weeks:[3,1]),
        CampusCourse(name:"体育",day:7,first:5,last:5,weeks:[2])
    ])

    func testCrossYearSingleColumnNeverShowsAnOffscreenTomorrow() throws {
        let source = CampusTerm(name:"冬",start:"2026-12-28",length:3,courses:[
            CampusCourse(name:"大学英语",place:"北 204",day:4,first:3,last:4,weeks:[1])
        ])
        let now = try XCTUnwrap(StudyClock.date("2026-12-30"))
        let focus = try XCTUnwrap(source.nextFocus(now))
        XCTAssertEqual(focus.label,"明天")
        let saturday = CourseWindow(days:7,selected:6,width:320,letter:27)
        XCTAssertEqual(saturday.count,1)
        XCTAssertEqual(saturday.dayTitle(6,term:source,week:1,now:now),"2027年1月2日 周六")
        XCTAssertFalse(saturday.shows(focus,term:source,week:1,selected:6,wholeWeek:false,now:now))
        let today = CourseWindow(days:7,selected:3,width:320,letter:27)
        XCTAssertEqual(today.dayTitle(3,term:source,week:1,now:now),"12月30日 周三")
        XCTAssertTrue(today.shows(focus,term:source,week:1,selected:3,wholeWeek:false,now:now))
        let wide = CourseWindow(days:7,selected:5,width:410,letter:15)
        XCTAssertEqual(wide.dayTitle(5,term:source,week:1,now:now),"1/1 周五")
        XCTAssertTrue(wide.shows(focus,term:source,week:1,selected:5,wholeWeek:false,now:now))
        XCTAssertTrue(saturday.shows(focus,term:source,week:1,selected:6,wholeWeek:true,now:now))
        XCTAssertFalse(saturday.shows(focus,term:source,week:2,selected:6,wholeWeek:true,now:now))
    }

    func testCourseAcrossBreakAndOddWeeks() throws {
        try term.validate()
        let date = try XCTUnwrap(StudyClock.date(term.start))
        func focus(_ minute:Int) -> CourseFocus? { term.nextFocus(date.addingTimeInterval(Double(minute)*60)) }
        XCTAssertEqual(focus(419)?.phase,.today)
        XCTAssertEqual(focus(420)?.label,"60 分钟后")
        XCTAssertEqual(focus(479)?.clock, "08:00")
        XCTAssertEqual(focus(479)?.clockNote, "08:00–09:40")
        XCTAssertEqual(focus(480)?.phase,.teaching)
        XCTAssertEqual(focus(480)?.clock, "至 08:45")
        XCTAssertEqual(focus(524)?.clockNote, "08:45 下课")
        XCTAssertEqual(focus(525)?.phase,.pause)
        XCTAssertEqual(focus(525)?.clock, "至 08:55")
        XCTAssertEqual(focus(534)?.clockNote, "08:55 继续")
        XCTAssertEqual(focus(535)?.phase,.teaching)
        XCTAssertEqual(focus(535)?.clockNote, "09:40 下课")
        XCTAssertEqual(focus(579)?.nextBell, date.addingTimeInterval(580 * 60))
        XCTAssertEqual(focus(580)?.clock, "14:00")
        XCTAssertEqual(focus(580)?.lesson.course.name,"体育")
        XCTAssertEqual(focus(13*1440+900)?.label,"明天")
        XCTAssertNil(focus(14*1440+580))
        XCTAssertEqual(term.currentRow(date.addingTimeInterval(527*60)),1)
        XCTAssertNil(term.currentRow(date.addingTimeInterval(22*3600)))
        let entries = term.lessons()
        for s in stride(from:-86400,through:1900000,by:7230) {
            let at = date.addingTimeInterval(Double(s))
            XCTAssertEqual(term.nextFocus(at)?.lesson.id,entries.first(where: { $0.end > at })?.id)
        }
    }

    func testLegacyBiweeklyLessonUsesSchoolDay() throws {
        let first = try XCTUnwrap(StudyClock.date(term.start)).addingTimeInterval(8*3600)
        let next = first.addingTimeInterval(14*86400)
        let record = ToolDates.Course(first: first, last: next, interval: 2, minutes: 45)
        XCTAssertEqual(record.remainingStart(at: first.addingTimeInterval(-3600)), first)
        XCTAssertNil(record.remainingStart(at: first.addingTimeInterval(7*86400)))
        XCTAssertEqual(record.remainingStart(at: next.addingTimeInterval(44*60+59)), next)
        XCTAssertNil(record.remainingStart(at: next.addingTimeInterval(45*60)))
        XCTAssertNil(record.remainingStart(at: next.addingTimeInterval(14*86400)))
    }

    func testSingleDigitCustomHourAndSecondBoundary() throws {
        let custom = CampusTerm(name:"早读",start:term.start,hours:[
            .init(start:"7:02",end:"7:35"), .init(start:"7:43",end:"8:17")
        ],courses:[CampusCourse(name:"听力",weeks:[1])])
        try custom.validate()
        let base = try XCTUnwrap(StudyClock.date(term.start))
        func at(_ second:Int) -> CourseFocus? { custom.nextFocus(base.addingTimeInterval(Double(second))) }
        XCTAssertEqual(at(422*60-1)?.label, "1 分钟后")
        XCTAssertEqual(at(455*60-1)?.clockNote, "07:35 下课")
        XCTAssertEqual(at(455*60)?.clockNote, "07:43 继续")
        XCTAssertEqual(at(463*60)?.clockNote, "08:17 下课")
        XCTAssertNil(at(497*60))
    }

    func testFoldNeverHidesAWeekendClass() throws {
        let now = try XCTUnwrap(StudyClock.date(term.start))
        XCTAssertEqual(term.dayCount(week:1,fold:true,now:now),5)
        XCTAssertEqual(term.dayCount(week:1,fold:false,now:now),7)
        XCTAssertEqual(term.dayCount(week:2,fold:true,now:now),7)
        XCTAssertEqual(term.dayCount(week:1,fold:true,now:now.addingTimeInterval(6*86400)),7)
    }

    func testInterfaceScopedByAccountAndService() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { store.removePersistentDomain(forName:suite) }
        let base = try XCTUnwrap(URL(string:"https://school.invalid/api/v1"))
        let main = CoursePreferences(base:base,owner:9,defaults:store)
        main.look = .ink
        main.showOnLaunch = true
        main.fold = true
        XCTAssertEqual(CoursePreferences(base:base,owner:9,defaults:store).look,.ink)
        XCTAssertFalse(CoursePreferences(base:base,owner:nil,defaults:store).showOnLaunch)
        XCTAssertFalse(CoursePreferences(base:base.appendingPathComponent("demo"),owner:9,defaults:store).fold)
        XCTAssertFalse(CoursePreferences(base:base,owner:11,defaults:store).showOnLaunch)
        main.reset()
        XCTAssertEqual(main.look,.sky)
        XCTAssertFalse(main.showOnLaunch)
    }
}
