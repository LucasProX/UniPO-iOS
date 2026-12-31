import Foundation
import XCTest
@testable import UniPOCore

final class CourseArchiveTests: XCTestCase {
    let term = CampusTerm(id: "fall", name: "秋", start: "2026-09-07", length: 32, courses: [
        CampusCourse(id: "math", name: "线性代数", place: "北 308", day: 3, weeks: [1,2,3,32], lead: 10)
    ])

    func testCrossWeekRestoreReloadAndRedo() throws {
        let before = CampusSchedule(term)
        let after = CampusSchedule(try term.editing("math", onlyWeek: 2, replacement: nil))
        var archive = CourseArchive()
        try archive.save(before: before, after: after, reason: "单次停课前")
        let data = try JSONEncoder().encode(archive)
        archive = try JSONDecoder().decode(CourseArchive.self, from: data)
        let first = try XCTUnwrap(archive.entries.first)
        XCTAssertEqual(first.reason, "单次停课前")
        XCTAssertEqual(first.courseCount, 1)
        let preview = try archive.preview(id: first.id, current: after)
        XCTAssertEqual(preview.changes.count, 1)
        XCTAssertEqual(preview.changes[0].addedWeeks, "第 2 周 · 9月16日 08:00")
        XCTAssertEqual(try archive.restore(preview, current: after), before)
        XCTAssertEqual(archive.entries.count, 1)
        let redo = try archive.preview(id: archive.entries[0].id, current: before)
        XCTAssertEqual(redo.changes[0].removedWeeks, "第 2 周 · 9月16日 08:00")
        XCTAssertEqual(try archive.restore(redo, current: before), after)
        XCTAssertEqual(after.current.courses.first?.lead, 10)
    }

    func testChangedOrClearedCopiesCannotBeApplied() throws {
        var archive = CourseArchive()
        let current = CampusSchedule(term)
        var next = term
        next.courses[0].place = "实验楼"
        next.courses[0].teacher = "赵老师"
        next.courses[0].notes = "携带电脑"
        next.courses[0].lead = 30
        next.hours[0].start = "08:02"
        let edited = CampusSchedule(next)
        try archive.save(before: current, after: edited)
        let preview = try archive.preview(id: archive.entries[0].id, current: edited)
        XCTAssertEqual(preview.changes.first?.title, "第 1 节作息")
        let item = try XCTUnwrap(preview.changes.last)
        XCTAssertTrue(item.before.contains("实验楼"))
        XCTAssertTrue(item.before.contains("赵老师"))
        XCTAssertTrue(item.before.contains("携带电脑"))
        XCTAssertTrue(item.after.contains("北 308"))
        XCTAssertTrue(item.after.contains("10 分钟"))
        XCTAssertThrowsError(try archive.restore(preview, current: current))
        archive.remove(id: preview.id)
        XCTAssertThrowsError(try archive.restore(preview, current: edited))
        XCTAssertThrowsError(try archive.preview(id: preview.id, current: edited))
        XCTAssertTrue(archive.entries.isEmpty)
    }

    func testBoundedCopiesAndNoHistoryForSelections() throws {
        var archive = CourseArchive()
        var other = term
        other.id = "spring"
        other.name = "春"
        var both = CampusSchedule(term)
        try both.save(other)
        var selected = both
        try selected.select(term.id)
        try archive.save(before: both, after: selected)
        XCTAssertTrue(archive.entries.isEmpty)
        try archive.save(before: selected, after: CampusSchedule(term))
        let preview = try archive.preview(id: archive.entries[0].id, current: CampusSchedule(term))
        XCTAssertTrue(preview.changes.contains { $0.direction == .add && $0.title.contains("线性代数") })
        for i in 0..<7 {
            other.name = "示例 \(i)"
            try archive.save(before: CampusSchedule(other), after: selected)
        }
        XCTAssertEqual(archive.entries.count, 5)
        XCTAssertEqual(archive.entries.first?.activeName, "示例 6")
        archive.clear()
        XCTAssertTrue(archive.entries.isEmpty)
    }

    func testLastBitOf32WeekTermAndBadInputs() throws {
        var other = term
        other.courses.append(CampusCourse(id:"new", name:"编程", day:3, weeks:[31]))
        try other.validate()
        other.courses[1].weeks = [32]
        XCTAssertThrowsError(try other.validate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("第 32 周"))
        }
        other.courses[1].weeks = [33]
        var history = CourseArchive()
        XCTAssertThrowsError(try history.save(before: CampusSchedule(term), after: CampusSchedule(other)))
        XCTAssertTrue(history.entries.isEmpty)
    }
}
