import Foundation
import XCTest
@testable import UniPOCore

final class CampusDateWindowTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 28_800)!

    private func instant(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    func testMonthIsMondayFirstWithLeapDaysAndNoAdjacentDates() {
        let input = CampusDateWindow(zone: zone)
        let feb = input.weeks(in: instant("2024-02-03T08:11:00+08:00"))
        XCTAssertEqual(feb.count, 5)
        XCTAssertTrue(feb.allSatisfy { $0.count == 7 })
        XCTAssertEqual(feb.flatMap { $0 }.compactMap { $0 }.count, 29)
        XCTAssertNil(feb[0][2])
        XCTAssertEqual(feb[0][3], instant("2024-02-01T00:00:00+08:00"))
        XCTAssertEqual(feb[4][3], instant("2024-02-29T00:00:00+08:00"))
        XCTAssertNil(feb[4][4])
        XCTAssertEqual(input.weeks(in: instant("2024-09-10T08:20:00+08:00")).count, 6)
        XCTAssertEqual(input.weeks(in: instant("2021-02-01T08:20:00+08:00")).count, 4)
    }

    func testAllowedMonthAndDaysRespectInclusiveEndpointsAtMidnight() {
        let start = instant("2026-12-01T00:00:00+08:00")
        let stop = instant("2027-01-01T00:00:00+08:00")
        let input = CampusDateWindow(zone: zone, bounds: start...stop)
        XCTAssertNil(input.month(-1, from: start))
        XCTAssertEqual(input.month(1, from: start), stop)
        XCTAssertNil(input.month(1, from: stop))
        XCTAssertEqual(input.month(-1, from: stop), start)
        XCTAssertFalse(input.permits(day: start.addingTimeInterval(-1)))
        XCTAssertTrue(input.permits(day: stop))
        XCTAssertFalse(input.permits(day: stop.addingTimeInterval(86_400)))
        XCTAssertEqual(input.choosing(day: stop, preserving: start.addingTimeInterval(1_000)), stop)
        XCTAssertNil(input.choosing(day: start.addingTimeInterval(-1), preserving: start))
    }

    func testSubminuteBoundsDoNotAllowAnInvalidEarlierTime() {
        let start = instant("2026-10-09T09:35:21+08:00")
        let stop = instant("2026-10-09T11:12:54+08:00")
        let input = CampusDateWindow(zone: zone, bounds: start...stop)
        XCTAssertNil(input.choosing(hour: 9, minute: 34, on: start))
        XCTAssertNil(input.choosing(hour: 24, on: start))
        XCTAssertNil(input.choosing(hour: 10, minute: 60, on: start))
        XCTAssertEqual(input.choosing(hour: 9, minute: 35, on: start), start)
        XCTAssertEqual(input.choosing(hour: 9, on: stop), start)
        XCTAssertEqual(input.choosing(hour: 11, on: start), stop)
        XCTAssertEqual(input.choosing(hour: 10, minute: 0, on: start), instant("2026-10-09T10:00:00+08:00"))
        XCTAssertEqual(input.clamp(start.addingTimeInterval(-100)), start)
        XCTAssertEqual(input.clamp(stop.addingTimeInterval(100)), stop)
    }

    func testDayChangePreservesLocalTimeAcrossYearBoundary() {
        let input = CampusDateWindow(zone: zone)
        let day = instant("2026-12-31T16:00:00Z")
        let selection = instant("2026-12-30T22:06:51+08:00")
        XCTAssertEqual(input.choosing(day: day, preserving: selection), instant("2027-01-01T22:06:51+08:00"))
        XCTAssertEqual(input.startOfMonth(day), day)
        XCTAssertEqual(input.choosing(day: selection, preserving: selection), selection)
    }

    func testWheelClipsDependentMonthsAndDaysAcrossYearAndLeapDay() {
        let start = instant("2023-12-27T11:20:10+08:00")
        let end = instant("2024-03-02T00:00:00+08:00")
        let input = CampusDateWindow(zone: zone, bounds: start...end)
        XCTAssertEqual(input.years, 2023...2024)
        XCTAssertEqual(input.months(in: 2023), [12])
        XCTAssertEqual(input.months(in: 2024), [1, 2, 3])
        XCTAssertEqual(input.days(in: 2024, month: 3), [1, 2])
        XCTAssertEqual(input.days(in: 2023, month: 12), [27, 28, 29, 30, 31])
        XCTAssertEqual(input.wheelDay(year: 2024, month: 2, day: 31), instant("2024-02-29T00:00:00+08:00"))
        XCTAssertEqual(input.wheelDay(year: 2024, month: 10, day: 30), end)
        XCTAssertNil(input.wheelDay(year: 2022, month: 10, day: 30))
        XCTAssertNil(input.wheelDay(year: 2023, month: 0, day: 12))
        XCTAssertFalse(input.days(in: 2023, month: 10).contains(11))
    }

    func testWheelOmitsSkippedCivilDateAndPreservesLaterFold() throws {
        let apia = CampusDateWindow(zone: try XCTUnwrap(TimeZone(identifier: "Pacific/Apia")))
        let days = apia.days(in: 2011, month: 12)
        XCTAssertFalse(days.contains(30))
        XCTAssertTrue(days.contains(31))
        let first = instant("2026-11-01T01:12:00-05:00")
        let end = instant("2026-11-01T01:46:00-05:00")
        let local = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let input = CampusDateWindow(zone: local, bounds: first...end)
        XCTAssertEqual(input.choosing(hour: 1, minute: 35, on: first), instant("2026-11-01T01:35:00-05:00"))
        XCTAssertNil(input.choosing(hour: 1, minute: 0, on: first))
    }

    func testLocalSpringForwardHourCannotBeChosenAsAnotherTime() throws {
        let local = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let input = CampusDateWindow(zone: local)
        let next = instant("2026-03-08T04:00:00-04:00")
        XCTAssertNil(input.choosing(hour: 2, minute: 30, on: next))
        XCTAssertNil(input.choosing(day: next, preserving: instant("2026-03-07T02:30:00-05:00")))
        XCTAssertEqual(input.choosing(hour: 3, minute: 5, on: next), instant("2026-03-08T03:05:00-04:00"))
    }
}
