import Foundation
import XCTest
@testable import UniPOCore

final class ToolTests: XCTestCase {
    func testExportReceiptUsesProviderNameWithoutExposingParentOrOldSuccess() throws {
        let name = "已签名的申请表 2.pdf"
        let folder = URL(fileURLWithPath:"private-student-folder",isDirectory:true)
        let saved = ToolSaveReceipt(.success(folder.appendingPathComponent(name)))
        XCTAssertEqual(saved,.saved(name))
        XCTAssertEqual(ToolSaveReceipt(.success(folder.appendingPathComponent("文件\u{202E}fdp"))),.saved(""))
        XCTAssertEqual(ToolSaveReceipt(.failure(CocoaError(.userCancelled))),.idle)
        XCTAssertEqual(ToolSaveReceipt(.failure(CancellationError())),.idle)
        XCTAssertEqual(ToolSaveReceipt(.failure(CocoaError(.fileWriteOutOfSpace))),.failed)
    }

    func testSelectReorderAndRejectDuplicates() throws {
        XCTAssertEqual(try ToolPages.order("", count: 3), [1, 2, 3])
        XCTAssertEqual(try ToolPages.order(" 4-2， 7 ", count: 8), [4, 3, 2, 7])
        XCTAssertEqual(try ToolPages.order("2,4-6", count: 7), [2, 4, 5, 6])
        for invalid in ["0", "-1", "6", "1-2-3", "1,,2", "2-4,4", "3-1,2"] {
            XCTAssertThrowsError(try ToolPages.order(invalid, count: 5))
        }
        XCTAssertThrowsError(try ToolPages.order("", count: 81))
    }

    func testWeightedGradesAndTarget() throws {
        let report = try ToolGrades(rows: [(3, 90), (1, 60)], scale: .bands)
        XCTAssertEqual(report.gpa, 3.25, accuracy: 1e-8)
        XCTAssertEqual(report.weightedMean, 82.5, accuracy: 1e-8)
        XCTAssertEqual(try report.required(target: 3.5, remaining: 4), 3.75, accuracy: 1e-8)
        XCTAssertGreaterThan(try report.required(target: 4, remaining: 4), 4)
        XCTAssertEqual(try report.required(target: 1, remaining: 4), 0)
        XCTAssertThrowsError(try report.required(target: 3, remaining: 0))
        XCTAssertEqual(ToolScale.linear.points(59.5), 0)
        XCTAssertEqual(ToolScale.linear.points(76), 2.6, accuracy: 1e-8)
        XCTAssertEqual(ToolScale.linear.points(100), 4)
    }

    func testGradesRejectInvalidInput() {
        XCTAssertThrowsError(try ToolGrades(rows: [], scale: .linear))
        XCTAssertThrowsError(try ToolGrades(rows: [(0, 50)], scale: .bands))
        XCTAssertThrowsError(try ToolGrades(rows: [(3, .nan)], scale: .linear))
        XCTAssertThrowsError(try ToolGrades(rows: [(1, 6)], scale: .gradePoint))
        XCTAssertThrowsError(try ToolGrades(rows: [(.infinity, 3)], scale: .gradePoint))
    }

    func testExamScoreCannotSilentlyClampUnreachableGoals() throws {
        XCTAssertEqual(try ToolGrades.examScore(coursework: 90, examWeight: 60, goal: 84), 80, accuracy: 1e-7)
        XCTAssertGreaterThan(try ToolGrades.examScore(coursework: 10, examWeight: 50, goal: 90), 100)
        XCTAssertEqual(try ToolGrades.examScore(coursework: 100, examWeight: 10, goal: 60), 0)
        XCTAssertThrowsError(try ToolGrades.examScore(coursework: 90, examWeight: 0, goal: 90))
    }

    func testCurrencyIsExactToACent() throws {
        XCTAssertEqual(try ToolHousehold.cents(" 001.20 "), 120)
        XCTAssertEqual(try ToolHousehold.cents("35.5"), 3550)
        XCTAssertEqual(try ToolHousehold.cents("0.01"), 1)
        XCTAssertEqual(try ToolHousehold.cents("0"), 0)
        for value in ["1.234", "1,034", "-0.5", "0e2", "1000000.01", "nan", "", ".", ".."] {
            XCTAssertThrowsError(try ToolHousehold.cents(value))
        }
    }

    func testSplitConservesCentsIncludingUnevenRemainders() throws {
        for n in 2...30 {
            let names = (0..<n).map { String($0) }
            let paid = (0..<n).map { ($0 * 793) % 321 }
            var net = paid
            let transfers = try ToolHousehold.settle(names: names, paid: paid)
            for item in transfers {
                XCTAssertGreaterThan(item.cents, 0)
                let payer = try XCTUnwrap(names.firstIndex(of: item.from))
                let payee = try XCTUnwrap(names.firstIndex(of: item.to))
                net[payer] += item.cents
                net[payee] -= item.cents
            }
            let total = paid.reduce(0, +)
            XCTAssertEqual(net.reduce(0, +), total)
            for i in net.indices { XCTAssertEqual(net[i], total / n + (i < total % n ? 1 : 0)) }
        }
        XCTAssertTrue(try ToolHousehold.settle(names: ["a", "b"], paid: [0, 0]).isEmpty)
        XCTAssertThrowsError(try ToolHousehold.settle(names: ["a", "a"], paid: [200, 100]))
    }

    func testRosterNamesAndContinuousRotation() throws {
        let names = try ToolHousehold.members(" 甲、乙， 丙\n丁,戊\n")
        XCTAssertEqual(names, ["甲", "乙", "丙", "丁", "戊"])
        XCTAssertEqual(try ToolHousehold.rotation(names: names, day: 2, count: 2), ["戊", "甲"])
        XCTAssertEqual(try ToolHousehold.rotation(names: names, day: 3, count: 2), ["乙", "丙"])
        XCTAssertThrowsError(try ToolHousehold.members("甲、乙，甲"))
        XCTAssertThrowsError(try ToolHousehold.members((1...201).map { String($0) }.joined(separator: ",")))
        XCTAssertThrowsError(try ToolHousehold.rotation(names: names, day: 1, count: 6))
    }

    func testCourseDatesUseLocalMidnightAndIncludeEndDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 17)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 16, hour: 8)))
        let middle = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: start))
        XCTAssertEqual(ToolDates.days(from: start, to: end, calendar: calendar), 14)
        XCTAssertTrue(ToolDates.occurrence(first: start, last: end, intervalWeeks: 2, on: end, calendar: calendar))
        XCTAssertFalse(ToolDates.occurrence(first: start, last: end, intervalWeeks: 2, on: middle, calendar: calendar))
        XCTAssertTrue(ToolDates.occurrence(first: start, last: end, intervalWeeks: 1, on: middle, calendar: calendar))
        XCTAssertFalse(ToolDates.occurrence(first: start, last: end, intervalWeeks: 0, on: start, calendar: calendar))
    }

    func testConflictsCheckEvenAndOddWeeksAndTouchingIntervals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 9)))
        let end = start.addingTimeInterval(60 * 86400)
        let primary = ToolDates.Course(first: start, last: end, interval: 2, minutes: 50)
        let opposite = ToolDates.Course(first: start.addingTimeInterval(7 * 86400), last: end, interval: 2, minutes: 50)
        let weekly = ToolDates.Course(first: start.addingTimeInterval(7 * 86400 + 60), last: end, interval: 1, minutes: 50)
        let adjacent = ToolDates.Course(first: start.addingTimeInterval(50 * 60), last: end, interval: 1, minutes: 45)
        XCTAssertFalse(ToolDates.conflict(primary, opposite, calendar: calendar))
        XCTAssertTrue(ToolDates.conflict(primary, weekly, calendar: calendar))
        XCTAssertFalse(ToolDates.conflict(primary, adjacent, calendar: calendar))
    }

    func testDocumentHasZIPStructureEscapesAndNoExternalLinks() throws {
        let bytes = try ToolDocuments.docx("声明 <测试> & 简历\n2026")
        XCTAssertTrue(bytes.starts(with: [0x50, 0x4b, 3, 4]))
        let raw = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(raw.contains("word/document.xml"))
        XCTAssertTrue(raw.contains("&lt;测试&gt; &amp; 简历"))
        XCTAssertFalse(raw.contains("TargetMode=\"External\""))
        XCTAssertEqual(Array(bytes.suffix(22).prefix(4)), [0x50, 0x4b, 5, 6])
        XCTAssertThrowsError(try ToolDocuments.docx(String(repeating: "中", count: 400_000)))
    }

    func testImageBundleUsesStandardCRCAndRejectsInvalidEntries() throws {
        var archive = ToolArchive()
        XCTAssertThrowsError(try archive.append(name: "../bad", content: Data()))
        try archive.append(name: "page-001.jpg", content: Data("123456789".utf8))
        let bytes = archive.finish()
        XCTAssertEqual(Array(bytes[14..<18]), [0x26, 0x39, 0xf4, 0xcb])
    }

    func testExportedCalendarEscapesSeparatorsAndFoldsLongLines() {
        let date = Date(timeIntervalSince1970: 0)
        let event = ToolDocuments.calendarEvent(id: UUID(), title: "数学,讨论;复盘\n教室",
            location: String(repeating: "实验楼", count: 35), start: date, end: date.addingTimeInterval(3600),
            weeks: 2, repeatUntil: date.addingTimeInterval(14 * 86400))
        XCTAssertTrue(event.contains("SUMMARY:数学\\,讨论\\;复盘\\n教室"))
        XCTAssertTrue(event.contains("DTSTART:19700101T000000Z"))
        XCTAssertTrue(event.contains("RRULE:FREQ=WEEKLY;INTERVAL=2;UNTIL=19700115T000000Z"))
        XCTAssertTrue(event.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
    }
}
