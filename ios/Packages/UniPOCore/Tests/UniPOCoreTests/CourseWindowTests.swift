import XCTest
@testable import UniPOCore

final class CourseWindowTests: XCTestCase {
    func testFocusAndWeekRemainStableAtDifferentWidths() {
        for count in [5,7] {
            for day in 1...7 {
                for width in [260.0,310.0,320.0,360.0,390.0,411.0,850.0] {
                    for letter in [13.0,15.0,18.0,25.0,30.0] {
                        let read = CourseWindow(days:count,selected:day,width:width,letter:letter)
                        XCTAssertTrue(read.days.contains(min(day,count)))
                        XCTAssertGreaterThanOrEqual(read.first,1)
                        XCTAssertLessThanOrEqual(read.days.upperBound,count + 1)
                        if read.count > 1 { XCTAssertGreaterThanOrEqual((width - 61)/Double(read.count)-19,letter * 6) }
                        let all = CourseWindow(days:count,selected:day,width:width,letter:letter,wholeWeek:true)
                        XCTAssertEqual(all.days,1..<(count+1))
                    }
                }
            }
        }
        XCTAssertEqual(CourseWindow(days:7,selected:3,width:390,letter:15).days,2..<5)
        XCTAssertEqual(CourseWindow(days:7,selected:3,width:375,letter:15).days,3..<5)
    }

    func testWideReadingGivesSinglePeriodItsRoomAndOnlyExpandsThatPeriod() {
        let visible = CourseWindow(days:7, selected:3, width:390, letter:15)
        let single = CampusCourse(name:"中国近现代史纲要", place:"南教302", day:3, first:2, last:2)
        let double = CampusCourse(name:"程序设计", place:"机房 2", day:2, first:2, last:3)
        let other = CampusCourse(name:"中国近现代史纲要", place:"南教302", day:7, first:1, last:1)
        let plan = CourseRowPlan(periods:4,base:58,letter:15,width:390,window:visible,courses:[single,double,other])
        XCTAssertEqual(plan.heights, [58,76,58,58])
        XCTAssertEqual(plan.offset(at:0),0)
        XCTAssertEqual(plan.offset(at:1.5),96)
        XCTAssertEqual(plan.offset(at:3)-plan.offset(at:1),134)
        XCTAssertEqual(plan.total,250)
        XCTAssertEqual(plan.offset(at:4),plan.total)
        XCTAssertEqual(plan.offset(at:100),plan.total)
        XCTAssertEqual(plan.offset(at:-1),0)
        let compact = CourseRowPlan(periods:4,base:54,letter:15,width:390,window:nil,courses:[single,double,other])
        XCTAssertEqual(compact.heights, [54,54,54,54])
    }

    func testSinglePeriodWithLongTitleSupportsThreeLinesAndAClassroom() {
        let name = "计算机网络系统设计实践基础"
        XCTAssertEqual(name.count, 13)
        XCTAssertEqual(CourseWindow.heading(name,columns:6,maxLines:3), "计算机网络\n系统设计\n实践基础")
        for letter in [15.0,18,22,26] {
            for width in [320.0,375,390,412] {
                let visible = CourseWindow(days:7,selected:3,width:width,letter:letter)
                let course = CampusCourse(name:name, place:"A-201", day:3, first:1, last:1)
                let plan = CourseRowPlan(periods:3,base:58,letter:letter,width:width,window:visible,courses:[course])
                let columns = Int(((width-59)/Double(visible.count)-18)/letter)
                let free = plan.heights[0] - 13 - letter * 1.25 - 3
                XCTAssertGreaterThanOrEqual(Int(free/(letter*1.3)), min(3, (name.count+columns-1)/columns))
                XCTAssertEqual(plan.heights[1], 58)
            }
        }
    }

    func testCompoundEndingsStayTogetherWithoutChangingTheCourseNameOrRowCount() {
        for name in ["计算机网络系统设计实践基础", "电子信息系统综合实验", "社会心理学研究方法", "艺术学专业课程设计"] {
            for columns in 4...7 {
                let rendered = CourseWindow.heading(name, columns: columns, maxLines: 3)
                XCTAssertEqual(rendered.replacingOccurrences(of: "\n", with: ""), name)
                let count = (name.count + columns - 1) / columns
                if count == 3, name.count >= 10, name.count - 4 <= 2 * columns {
                    let parts = rendered.split(separator: "\n")
                    XCTAssertEqual(parts.count, count)
                    XCTAssertTrue(parts.allSatisfy { (2...columns).contains($0.count) })
                    XCTAssertEqual(parts.last, name.suffix(4))
                    XCTAssertEqual(CourseWindow.heading(name, columns: columns, maxLines: 2), name)
                }
            }
        }
    }

    func testLongNamesKeepACompleteLastLineInGridAndArtwork() {
        let seminar = "中国近现代史纲要专题课"
        XCTAssertEqual(CourseWindow.heading(seminar, columns:5, maxLines:3), "中国\n近现代史\n纲要专题课")
        XCTAssertEqual(CourseWindow.heading(seminar, columns:5, maxLines:2), seminar)
        for columns in 3...11 {
            for lines in 3...6 {
                let name = String(repeating:"课", count:columns*(lines-1)+1)
                let parts = CourseWindow.heading(name, columns:columns, maxLines:lines).split(separator:"\n")
                XCTAssertEqual(parts.count, lines)
                XCTAssertEqual(parts.joined(), name)
                XCTAssertTrue(parts.allSatisfy { (2...columns).contains($0.count) })
                XCTAssertEqual(CourseWindow.heading(name, columns:columns, maxLines:lines-1), name)
            }
        }
        for mixed in ["AI 计算机网络系统设计实践基础","中国近现代史\n纲要专题课","🎨 艺术史专题课"] {
            XCTAssertEqual(CourseWindow.heading(mixed, columns:3, maxLines:6), mixed)
        }
    }

    func testNewLessonAlwaysIncludesTheSelectedTeachingWeek() {
        for length in [1,12,16,17,20,32] {
            let term = CampusTerm(name:"春季",start:"2026-02-23",length:length)
            for week in 1...length {
                let defaults = term.initialWeeks(at:week)
                XCTAssertTrue(defaults.contains(week))
                XCTAssertEqual(defaults, week > 16 ? [week] : Array(1...min(length,16)))
                XCTAssertNoThrow(try CampusCourse(name:"高数", weeks:defaults).validate(for:term))
            }
        }
    }

    func testHeadingsPreserveWordsAndMixedScripts() {
        XCTAssertEqual(CourseWindow.heading("中国近代史",columns:5),"中国近代史")
        XCTAssertEqual(CourseWindow.heading("中国近代史",columns:3),"中国\n近代史")
        XCTAssertEqual(CourseWindow.heading("中国近现代史纲要",columns:6),"中国近现代史\n纲要")
        XCTAssertEqual(CourseWindow.heading("中国近现代史纲要",columns:5,maxLines:3),"中国\n近现代史\n纲要")
        XCTAssertEqual(CourseWindow.heading("计算机组成原理",columns:5),"计算机组成\n原理")
        for title in ["C++ 程序设计","A\nB","中国近代史","大学数学","工程训练与安全实践","阅读与写作","课表🎨设计"] {
            for columns in 3...9 {
                let value = CourseWindow.heading(title,columns:columns)
                guard value != title else { continue }
                XCTAssertEqual(value.replacingOccurrences(of:"\n",with:""),title)
                XCTAssertTrue(value.split(separator:"\n").allSatisfy{ (2...columns).contains($0.count) })
            }
        }
    }
}
