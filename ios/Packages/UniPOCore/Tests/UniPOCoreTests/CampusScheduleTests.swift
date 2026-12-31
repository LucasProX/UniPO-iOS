import Foundation
import XCTest
@testable import UniPOCore

final class CampusScheduleTests: XCTestCase {
    func testEditingOlderTermPreservesActiveScheduleAndAlerts() throws {
        let current = example
        var old = CampusTerm(name:"上一学期",start:"2025-09-01")
        var book = CampusSchedule(old)
        try book.save(current)
        old.name = "去年秋季"
        try book.save(old)
        XCTAssertEqual(book.current,current)
        XCTAssertEqual(book.current.lessons().first?.course.lead,15)
        XCTAssertEqual(book.terms.first?.name,old.name)
        try book.select(old.id)
        XCTAssertEqual(book.current,old)
        XCTAssertEqual(old.outsideTermLabel(old.monday(0)),"尚未开学")
        XCTAssertNil(old.outsideTermLabel(old.monday(1)))
        XCTAssertNil(old.outsideTermLabel(old.monday(old.length + 1).addingTimeInterval(-1)))
        XCTAssertEqual(old.outsideTermLabel(old.monday(old.length + 1)),"学期已结束")
    }

    func testEmptyGridCellOnlyAddsTheSelectedWeekOverAnOddWeekClass() throws {
        let term = example
        var lesson = CampusCourse(name:"实验",day:3,first:5,last:6,weeks:term.initialWeeks(at:10,fromCell:true))
        let updated = try term.editing(nil,replacement:lesson)
        XCTAssertEqual(updated.lessons(week:10).map(\.course.name),["实验"])
        XCTAssertTrue(updated.lessons(week:12).isEmpty)
        XCTAssertEqual(updated.lessons(week:3).map(\.course.name),["程序设计，实践"])
        lesson.weeks = term.initialWeeks(at:10)
        XCTAssertThrowsError(try term.editing(nil,replacement:lesson))
        for week in 1...term.length { XCTAssertEqual(term.initialWeeks(at:week,fromCell:true),[week]) }
    }

    private var monday: String { "2026-03-02" }

    func testRemainingTeachingWeeksAndSingleMoveUseDifferentReminderWindows() throws {
        let term = example
        var course = term.courses[0]
        course.lead = 37
        try course.validate(for:term)
        let weeks = term.occurrences(of:course)
        let when = weeks[1].start.addingTimeInterval(-37*60)
        XCTAssertTrue(term.reminderAvailable(for:course,now:when))
        course.weeks = [weeks[1].week]
        XCTAssertFalse(term.reminderAvailable(for:course,now:when))
        XCTAssertTrue(term.reminderAvailable(for:course,now:when.addingTimeInterval(-1)))
        course.lead = -1
        XCTAssertTrue(term.reminderAvailable(for:course,now:weeks.last!.end))
        course.lead = 1440
        try course.validate(for:term)
        course.lead = 1441
        XCTAssertThrowsError(try course.validate(for:term))
    }

    func testPersonalOverlapNamesExactSelectedWeekButDoesNotBlockSaving() throws {
        let term = example
        let third = try XCTUnwrap(term.lessons(week:3).first)
        let local = StudyBlock(id:"a",title:"面试",start:third.start.addingTimeInterval(-3600),minutes:70)
        var row = third.course
        let warning = try XCTUnwrap(term.scheduleOverlap(row,local:[local]))
        XCTAssertTrue(warning.contains("第 3 周"))
        XCTAssertTrue(warning.contains("面试"))
        XCTAssertTrue(warning.contains("2026-03-18"))
        XCTAssertNoThrow(try term.editing(row.id,replacement:row))
        row.weeks = [1,7]
        XCTAssertNil(term.scheduleOverlap(row,local:[local]))
        row.weeks = [3]
        let edge = StudyBlock(id:"b",title:"复习",start:third.end,minutes:20)
        XCTAssertNil(term.scheduleOverlap(row,local:[edge]))
    }
    private var example: CampusTerm {
        let course = CampusCourse(id:"4e62bb50-6111-4314-b48a-654c822ea150",name:"程序设计，实践",place:"机房 2",day:3,
                                  first:5,last:6,color:2,weeks:[1,3,7],teacher:"陈老师",notes:"带练习册",lead:15)
        return CampusTerm(name:"春季课表",start:monday,length:18,courses:[course])
    }

    func testOneClassMoveDoesNotDestroyTheSeriesAndMoveConflictsAreRejected() throws {
        let term = example
        let original = term.courses[0]
        var move = original
        move.day = 7
        move.weeks = [4]
        let changed = try term.editing(original.id,onlyWeek:3,replacement:move)
        XCTAssertEqual(changed.courses.count,2)
        XCTAssertEqual(changed.courses[0].weeks,[1,7])
        XCTAssertNotEqual(changed.courses[0].id,changed.courses[1].id)
        XCTAssertEqual(changed.lessons(week:4).first?.course.day,7)
        XCTAssertEqual(changed.lessons().count,3)
        XCTAssertEqual(changed.lessons().first?.clock,"14:00–15:40")
        let skipped = try changed.editing(original.id,onlyWeek:7,replacement:nil)
        XCTAssertEqual(skipped.courses[0].weeks,[1])
        XCTAssertThrowsError(try term.editing(nil,replacement:CampusCourse(name:"冲突",day:3,first:6,last:7,weeks:[7])))
        XCTAssertThrowsError(try term.editing(original.id,onlyWeek:2,replacement:nil))
        XCTAssertThrowsError(try term.editing(original.id,onlyWeek:3,replacement:original))
        XCTAssertEqual(term.week(try XCTUnwrap(StudyClock.date("2026-03-01"))),0)
    }

    func testCustomHoursAndMultipleTermsDoNotCorruptExistingData() throws {
        var book = CampusSchedule(example)
        var term = CampusTerm(name:"春学期",start:"2027-02-22")
        try book.save(term)
        XCTAssertEqual(book.current.id,term.id)
        term.hours[1].start = "08:44"
        XCTAssertThrowsError(try book.save(term))
        XCTAssertEqual(book.current.hours[1].start,"08:55")
        term.hours[1].start = "08:45"
        try book.save(term)
        try book.remove(term.id)
        try book.validate()
        XCTAssertEqual(book.current.courses.count,1)
        XCTAssertThrowsError(try book.remove(book.active))
    }

    func testTwoTypesOfTableAndExplicitReviewOfBadOrDuplicateRows() throws {
        XCTAssertEqual(try CourseText.weeks("第１～１６周（单周）",length:16),[1,3,5,7,9,11,13,15])
        XCTAssertEqual(try CourseText.weeks("1-4单、5-8双",length:16),[1,3,6,8])
        XCTAssertEqual(try CourseText.hours("第一至第二节"),1...2)
        XCTAssertEqual(try CourseText.weekday("星期天"),7)
        XCTAssertThrowsError(try CourseText.hours("1,3"))
        XCTAssertThrowsError(try CourseText.hours("1-9223372036854775807"))
        XCTAssertThrowsError(try CourseText.weeks("1-125",length:16))
        let weekly = "节次\t星期一\t星期二\t星期三\n1-2\t\"高等数学\n1-12周\n南 302\"\t\t\n"
        let rows = try CourseText.parse(weekly)
        let checked = CourseBatch(lines:rows,term:example)
        XCTAssertEqual(checked.result.courses.last?.place,"南 302")
        XCTAssertTrue(checked.canSave)
        var next = try CourseText.parse(CourseText.sample)
        let duplicate = next[0]
        next.append(duplicate)
        next.append(CourseImportLine(label:"第 5 行",name:"高等物理",day:"周五",periods:"1-3",weeks:"1-125"))
        let bad = CourseBatch(lines:next,term:example)
        XCTAssertFalse(bad.canSave)
        XCTAssertEqual(bad.errors,2)
        XCTAssertTrue(bad.checks[2].duplicate)
        next[1].include = false
        next[3].weeks = "1-12"
        let ready = CourseBatch(lines:next,term:example)
        XCTAssertTrue(ready.canSave)
        XCTAssertEqual(ready.added,2)
        XCTAssertThrowsError(try CourseText.cells("\"broken"))
    }

    func testCalendarAcceptsWeeklyExclusionsAndRejectsAmbiguousEvents() throws {
        let text = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        SUMMARY:兴趣课
        DTSTART;TZID=Asia/Shanghai:20260302T080000
        DTEND;TZID=Asia/Shanghai:20260302T094000
        RRULE:FREQ=WEEKLY;COUNT=4;INTERVAL=2
        EXDATE:20260316T000000Z
        BEGIN:VALARM
        DESCRIPTION:不应当导入这段
        END:VALARM
        END:VEVENT
        END:VCALENDAR
        """
        let row = try XCTUnwrap(CourseCalendar.read(Data(text.utf8),term:example).first)
        XCTAssertEqual(row.weeks,"1、5、7")
        XCTAssertTrue(row.notes.isEmpty)
        let unbounded = text.replacingOccurrences(of:"COUNT=4;",with:"")
        let conflict = try CourseCalendar.read(Data(unbounded.utf8),term:example)
        XCTAssertEqual(CourseBatch(lines:conflict,term:example).errors,1)
    }

    private func workbook(_ sheet:String) throws -> Data {
        var zip = ToolArchive()
        try zip.append(name:"xl/workbook.xml",content:Data(#"<workbook><sheets><sheet name="春季课表"/></sheets></workbook>"#.utf8))
        try zip.append(name:"xl/sharedStrings.xml",content:Data("<sst><si><t>线性代数\n1-18周\n北 309</t></si></sst>".utf8))
        try zip.append(name:"xl/worksheets/sheet1.xml",content:Data(sheet.utf8))
        return zip.finish()
    }

    func testExcelSharedStringsMergedRowsAndUntrustedReferences() throws {
        let sheet = """
        <worksheet><sheetData>
        <row><c r="A1"><v>节次</v></c><c r="B1"><v>周一</v></c><c r="C1"><v>周二</v></c><c r="D1"><v>周三</v></c></row>
        <row><c r="A2"><v>1</v></c><c r="B2" t="s"><v>0</v></c></row>
        <row><c r="A3"><v>2</v></c></row>
        </sheetData><mergeCells><mergeCell ref="B2:B3"/></mergeCells></worksheet>
        """
        let book = try workbook(sheet)
        let page = try XCTUnwrap(CourseSheetInput.readWorkbook(book).first)
        XCTAssertEqual(page.name,"春季课表")
        let line = try XCTUnwrap(page.parse().first)
        XCTAssertEqual(line.periods,"1-2")
        XCTAssertEqual(line.name,"线性代数")
        XCTAssertEqual(line.place,"北 309")
        XCTAssertTrue(CourseBatch(lines:[line],term:example).canSave)
        XCTAssertThrowsError(try CourseSheetInput.readWorkbook(workbook("<!DOCTYPE worksheet>" + sheet)))
        XCTAssertThrowsError(try CourseSheetInput.readWorkbook(workbook(sheet.replacingOccurrences(of:"A3",with:"A900000"))))
        var broken = book
        broken[50] ^= 1
        XCTAssertThrowsError(try CourseSheetInput.readWorkbook(broken))
    }

    func testScreenshotGridKeepsUncertainRowsEditable() throws {
        var grid = CourseScan()
        grid.columns = 5
        let words: [CourseScan.Text] = [
            .init(x:0.01,y:0.14,content:"1-2"),.init(x:0.17,y:0.04,content:"周一"),
            .init(x:0.17,y:0.13,content:"离散数学"),.init(x:0.17,y:0.16,content:"1-12周"),
            .init(x:0.17,y:0.18,content:"南302"),.init(x:0.36,y:0.30,content:"设计基础"),
            .init(x:0.36,y:0.32,content:"1-125周")
        ]
        var lines = try grid.group(words,term:example)
        XCTAssertEqual(lines.count,2)
        XCTAssertEqual(lines[0].place,"南302")
        XCTAssertEqual(lines[1].periods,"3-4")
        XCTAssertEqual(CourseBatch(lines:lines,term:example).errors,1)
        lines[1].weeks = "1-12双"
        XCTAssertTrue(CourseBatch(lines:lines,term:example).canSave)
        grid.rows = 13
        XCTAssertThrowsError(try grid.group(words,term:example))
    }

    func testReadAndroidClientFiles() throws {
        var base = URL(fileURLWithPath:#filePath)
        for _ in 0..<10 {
            base.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath:base.appendingPathComponent("scripts/fixtures/schedule").path) { break }
        }
        let folder = base.appendingPathComponent("scripts/fixtures/schedule")
        var empty = example
        empty.courses = []
        let file = try CourseExchange.imported(Data(contentsOf:folder.appendingPathComponent("android.json")))
        let csv = try CourseText.parse(String(contentsOf:folder.appendingPathComponent("android.csv"),encoding:.utf8))
        let ics = try CourseCalendar.read(Data(contentsOf:folder.appendingPathComponent("android.ics")),term:empty)
        for term in [file,CourseBatch(lines:csv,term:empty).result,CourseBatch(lines:ics,term:empty).result] {
            let row = try XCTUnwrap(term.courses.first)
            XCTAssertEqual(row.weeks,[1,3,7])
            XCTAssertEqual(row.name,"程序设计，实践")
            XCTAssertEqual(row.place,"机房 2")
            XCTAssertEqual(row.notes + row.teacher,"")
            XCTAssertEqual(row.lead,-1)
            XCTAssertEqual(term.lessons().map(\.start),example.lessons().map(\.start))
        }
    }

    func testFilesCanRoundTripWithoutPrivateData() throws {
        let term = example
        let editable = try CourseExchange.editable(term)
        let csv = try CourseExchange.csv(term)
        let calendar = try CourseExchange.calendar(term,alarms:false)
        for output in [editable,csv,calendar] {
            let raw = String(decoding:output,as:UTF8.self)
            XCTAssertFalse(raw.contains("陈老师"))
            XCTAssertFalse(raw.contains("带练习册"))
            XCTAssertFalse(raw.contains("BEGIN:VALARM"))
        }
        let copy = try CourseExchange.imported(editable)
        XCTAssertEqual(copy.courses[0].lead,-1)
        XCTAssertNotEqual(copy.courses[0].id,term.courses[0].id)
        XCTAssertEqual(try CourseText.parse(String(decoding:csv,as:UTF8.self)).first?.name,"程序设计，实践")
        XCTAssertEqual(try CourseCalendar.read(calendar,term:term).first?.weeks,"1、3、7")
        let alarm = try CourseExchange.calendar(term,details:true)
        XCTAssertTrue(String(decoding:alarm,as:UTF8.self).contains("TRIGGER:-PT15M"))
        var unsafe = term
        unsafe.courses[0].name = "=1+2"
        XCTAssertTrue(String(decoding:try CourseExchange.csv(unsafe),as:UTF8.self).contains("'=1+2"))
        if let folder = ProcessInfo.processInfo.environment["UNIPO_TIMETABLE_FIXTURE_OUTPUT"] {
            let root = URL(fileURLWithPath:folder)
            try editable.write(to:root.appendingPathComponent("swift.json"))
            try csv.write(to:root.appendingPathComponent("swift.csv"))
            try calendar.write(to:root.appendingPathComponent("swift.ics"))
        }
    }
}
