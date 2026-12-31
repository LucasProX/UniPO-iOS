import XCTest
@testable import UniPOCore

final class CourseArtworkTests: XCTestCase {
    private func semester() -> CampusTerm {
        CampusTerm(id: "school-key", name: "个人教务系统里的学期", start: "2026-10-26", length: 32,
                   courses: [
                       CampusCourse(id:"original", name:"中国近代史", place:"图书馆 A201", day:1,
                                    first:1, last:1, color:6, weeks:[1,10], teacher:"老师甲", notes:"自己的备注", lead:30),
                       CampusCourse(name:"计算机网络系统设计实践基础", place:"教学楼西区 205", day:7,
                                    first:2, last:2, weeks:[10]),
                       CampusCourse(name:"C++ 程序设计", place:"机房1", day:3, first:4, last:5, weeks:[10]),
                       CampusCourse(name:"另一周的实践课", place:"实验楼 2", day:2, first:1, last:1, weeks:[2])
                   ])
    }

    func testShareIncludesOnlyChosenWeekAndNoContactOrAccountDetails() throws {
        let source = semester()
        let proof = try CourseArtwork(term: source, week: 10, includePlaces: false)
        XCTAssertEqual(proof.dateRange, "2026-12-28 – 2027-01-03")
        XCTAssertEqual(proof.term.courses.map(\.name), ["中国近代史", "计算机网络系统设计实践基础", "C++ 程序设计"])
        XCTAssertFalse(proof.hasPlaces)
        XCTAssertNotEqual(source.name, proof.term.name)
        XCTAssertNotEqual(source.id, proof.term.id)
        XCTAssertNotEqual(source.courses.first?.id, proof.term.courses.first?.id)
        XCTAssertTrue(proof.term.courses.allSatisfy {
            $0.teacher.isEmpty && $0.notes.isEmpty && $0.place.isEmpty && $0.weeks == [10] && $0.lead == -1
        })
        XCTAssertEqual(proof.term.courses.first?.color, 6)
        XCTAssertEqual(proof.term.courses.map(\.day), [1,7,3])
        XCTAssertEqual(source.courses[0].weeks, [1,10])
        XCTAssertEqual(source.courses[0].notes, "自己的备注")
        XCTAssertNoThrow(try proof.term.validate())
        let explicit = try CourseArtwork(term: source, week: 10, includePlaces: true)
        XCTAssertTrue(explicit.hasPlaces)
        XCTAssertEqual(explicit.term.courses.map(\.place), ["图书馆 A201", "教学楼西区 205", "机房1"])
        XCTAssertTrue(explicit.term.courses.allSatisfy { $0.teacher.isEmpty && $0.notes.isEmpty })
    }

    func testExportBalancesChineseAndGivesLongSingleLessonsAndClassroomsRoom() throws {
        let proof = try CourseArtwork(term: semester(), week: 10, includePlaces: true)
        let names = proof.term.courses.map { CourseWindow.heading($0.name, columns:CourseArtwork.columns, maxLines:5) }
        XCTAssertEqual(CourseArtwork.columns, 6)
        XCTAssertEqual(names, ["中国近代史", "计算机网络\n系统设计\n实践基础", "C++ 程序设计"])
        let size = CourseArtwork.letter
        let second = proof.rows.heights[1]
        let available = second - 11 - (size * 1.25 + 3) * 2
        XCTAssertGreaterThanOrEqual(available, 3 * size * 1.3)
        XCTAssertGreaterThan(second, proof.rows.heights[0])
        XCTAssertEqual(proof.rows.heights[2], CourseArtwork.base)
        XCTAssertEqual(proof.rows.heights[3], CourseArtwork.base)
        XCTAssertEqual(proof.rows.offset(at:2), proof.rows.heights[0] + second)
        XCTAssertEqual(proof.rows.heights.count, proof.term.hours.count)
        XCTAssertFalse(proof.containsLongText)
    }

    func testExportRejectsInvalidEmptyWeeksAndBoundsOversizeRows() throws {
        var source = semester()
        for week in [0, -1, 3, 33] {
            XCTAssertThrowsError(try CourseArtwork(term: source, week: week, includePlaces: false))
        }
        source.courses[0].name = String(repeating:"课",count:60)
        source.courses[0].place = String(repeating:"楼",count:80)
        let plan = try CourseArtwork(term:source,week:10,includePlaces:true)
        XCTAssertTrue(plan.containsLongText)
        XCTAssertLessThanOrEqual(plan.rows.heights[0], 160)
        source.courses[0].color = 99
        XCTAssertThrowsError(try CourseArtwork(term:source,week:10,includePlaces:true))
    }

    func testWeekPickerKeepsCurrentAndViewedWeekIndependentAtYearBoundary() throws {
        let source = semester()
        let date = try XCTUnwrap(StudyClock.date("2027-01-03"))
        let choices = CourseWeekOption.choices(for:source,selected:18,now:date)
        XCTAssertEqual(choices.map(\.id), Array(1...32))
        XCTAssertEqual(choices.filter(\.selected).map(\.id), [18])
        XCTAssertEqual(choices.filter(\.current).map(\.id), [10])
        XCTAssertEqual(choices[9].start, "12.28")
        XCTAssertEqual(choices[9].sunday, "2027-01-03")
        XCTAssertEqual(choices[10].monday, "2027-01-04")
        let next = CourseWeekOption.choices(for:source,selected:11,now:date.addingTimeInterval(86400))
        XCTAssertTrue(next[10].selected && next[10].current)
        let before = try XCTUnwrap(StudyClock.date("2026-10-25"))
        XCTAssertFalse(CourseWeekOption.choices(for:source,selected:1,now:before).contains(where:\.current))
    }

    func testCampusWeekRangeKeepsYearsVisibleAcrossNewYearAndWhenBrowsingAnotherYear() throws {
        let date = try XCTUnwrap(StudyClock.date("2027-01-01"))
        let across = CourseWeekRange(term: semester(), week: 10, now: date)
        XCTAssertTrue(across.changesYear)
        XCTAssertEqual(across.first, "2026.12.28")
        XCTAssertEqual(across.last, "2027.1.3")
        XCTAssertEqual(across.spoken, "2026年12月28日 至 2027年1月3日")
        let previous = CourseWeekRange(term: semester(), week: 9, now: date)
        XCTAssertFalse(previous.changesYear)
        XCTAssertEqual(previous.first, "2026.12.21")
        XCTAssertEqual(previous.last, "12.27")
        let next = CourseWeekRange(term: semester(), week: 11, now: date)
        XCTAssertEqual(next.first, "1.4")
        XCTAssertEqual(next.last, "1.10")
    }

    func testTodayTracksCampusMidnightAndPinnedDaysDoNotSlide() throws {
        let monday = try XCTUnwrap(StudyClock.date("2027-01-04"))
        let sunday = monday.addingTimeInterval(-1)
        var selection = CourseDateSelection()
        XCTAssertEqual(selection.week(in: semester(), now: sunday), 10)
        XCTAssertEqual(selection.day(now: sunday), 7)
        XCTAssertEqual(selection.week(in: semester(), now: monday), 11)
        XCTAssertEqual(selection.day(now: monday), 1)
        selection.browse(week: 10, now: sunday)
        XCTAssertEqual(selection.day(now: monday), 7)
        selection.browse(week: 10, day: 3, now: monday)
        selection.browse(week: 12, now: monday)
        selection.browse(week: 33, day: 8, now: monday)
        XCTAssertEqual(selection.week(in: semester(), now: monday), 12)
        XCTAssertEqual(selection.day(now: monday), 3)
        selection = CourseDateSelection()
        XCTAssertEqual(selection.day(now: monday), 1)
        XCTAssertEqual(selection.week(in: semester(), now: monday), 11)
        let before = try XCTUnwrap(StudyClock.date("2026-10-25"))
        XCTAssertEqual(selection.week(in: semester(), now: before), 1)
    }

    func testRoundingNeverMakesAThirdCharacterDisappearFromAFullWeekCell() {
        for width in 320...460 {
            let cell = (Double(width) - 12 - 36) / 7 - 2
            let sizing = CourseOverviewCell(width:cell)
            let usable = cell - sizing.inset * 2 - 1
            let letter = sizing.letter
            let columns = sizing.columns
            XCTAssertGreaterThanOrEqual(columns,3)
            let title = CourseWindow.heading("中国近代史",columns:columns,maxLines:3)
            XCTAssertFalse(title.split(separator:"\n").contains { $0.count == 1 })
            XCTAssertLessThanOrEqual(Double(columns)*letter,usable + 0.0001)
        }
        XCTAssertEqual(CourseWindow.columns(width:32.9,letter:11), 2)
        XCTAssertEqual(CourseWindow.columns(width:33 - 1e-10,letter:11), 3)
        XCTAssertEqual(CourseWindow.columns(width:.nan,letter:11), 1)
    }

    func testFoldedWeekendUsesVisibleFridayForToolbarAndAgendaTransition() throws {
        let term = semester()
        let monday = try XCTUnwrap(StudyClock.date("2027-01-04"))
        let sunday = monday.addingTimeInterval(-1)
        var selection = CourseDateSelection()
        selection.browse(week:10,day:7,now:sunday)
        XCTAssertEqual(selection.displayedDay(in:term,week:10,fold:true,overview:false,now:sunday),7)
        selection.browse(week:11,now:sunday)
        let shown = selection.displayedDay(in:term,week:11,fold:true,overview:false,now:sunday)
        XCTAssertEqual(shown,5)
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:true,overview:true,now:sunday),5)
        XCTAssertEqual(selection.displayedDay(in:term,week:10,fold:true,overview:false,now:monday),7)
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:false,overview:false,now:sunday),7)
        selection.browse(week:11,day:shown,now:sunday)
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:false,overview:false,now:sunday),5)
        selection.browse(week:11,day:7,now:sunday)
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:false,overview:false,now:sunday),7)
    }

    func testOverviewFollowsTodayOnlyInActualWeek() throws {
        let term = semester()
        let monday = try XCTUnwrap(StudyClock.date("2027-01-04"))
        var selection = CourseDateSelection()
        selection.browse(week:11,day:3,now:monday)
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:true,overview:true,now:monday),1)
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:true,overview:false,now:monday),3)
        XCTAssertEqual(selection.displayedDay(in:term,week:12,fold:true,overview:true,now:monday),3)
        let weekend = try XCTUnwrap(StudyClock.date("2027-01-10"))
        XCTAssertEqual(selection.displayedDay(in:term,week:11,fold:true,overview:true,now:weekend),7)
    }

    func testFullWeekSinglePeriodReservesThreeLinesAtAllSupportedWidths() {
        let single = CampusCourse(name:"中国近现代史纲要",day:7,first:2,last:2)
        let other = CampusCourse(name:"高数",day:3,first:1,last:1)
        for width in 320...460 {
            let plan = CourseRowPlan.overview(periods:4,width:Double(width),days:7,courses:[single,other])
            let cell = CourseOverviewCell(width:(Double(width)-48)/7 - 2)
            let required = min(3,(single.name.count + cell.columns - 1)/cell.columns)
            XCTAssertGreaterThanOrEqual(plan.heights[1] - 10,Double(required) * 1.3 * cell.letter)
            XCTAssertEqual(plan.heights[0],54)
            XCTAssertEqual(plan.heights[2],54)
            XCTAssertEqual(plan.offset(at:2),plan.heights[0] + plan.heights[1])
        }
        let folded = CourseRowPlan.overview(periods:4,width:320,days:5,courses:[single,other])
        XCTAssertEqual(folded.heights,[54,54,54,54])
    }
}
