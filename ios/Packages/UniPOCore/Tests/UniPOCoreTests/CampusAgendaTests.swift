import Foundation
import XCTest
@testable import UniPOCore

final class CampusAgendaTests: XCTestCase {
    func testFailuresKeepPreviousAndEmptyClearsOnlyMatchingSource() throws {
        // Old links can still open their product. No market transaction is a diary source.
        XCTAssertNil(AppointmentSource(rawValue: "校园面交"))
        var agenda = CampusAgenda()
        let when = try XCTUnwrap(ActivityTime.parse("2026-11-02T23:50:00+08:00"))
        let a = CampusAppointment(source: .meetup, key:"1", title:"一起复习", at:when, link:.post(1))
        let b = CampusAppointment(source: .activity, key:"1", title:"读书会", at:when.addingTimeInterval(-600), link:.activity(1))
        agenda.receive(.meetup, items:[a,a,b])
        XCTAssertEqual(agenda.rows, [a])
        agenda.receive(.activity, items:[b])
        XCTAssertEqual(agenda.rows, [b,a])
        XCTAssertEqual(agenda.shown(on:when.addingTimeInterval(1000)).count, 2)
        XCTAssertEqual(agenda.shown(on:nil, now:when.addingTimeInterval(1200)), [a])
        XCTAssertEqual(agenda.conflicts(at:when, minutes:30, ignoring:.post(1)), [b.block])
        XCTAssertTrue(agenda.conflicts(at:when.addingTimeInterval(1800), minutes:30).isEmpty)
        let lesson = StudyBlock(id:"local", title:"高数", start:when, minutes:60)
        XCTAssertEqual(agenda.conflicts(at:when.addingTimeInterval(1800), minutes:30, local:[lesson]), [lesson])
        agenda.receive(.activity, items:nil)
        XCTAssertEqual(agenda.rows, [b,a])
        XCTAssertEqual(agenda.unavailable, [.activity])
        agenda.receive(.activity, items:[])
        XCTAssertTrue(agenda.unavailable.isEmpty)
        XCTAssertEqual(agenda.rows, [a])
    }
}
