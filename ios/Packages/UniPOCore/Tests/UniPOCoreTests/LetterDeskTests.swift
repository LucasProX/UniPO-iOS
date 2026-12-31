import Foundation
import XCTest
@testable import UniPOCore

final class LetterDeskTests: XCTestCase {
    func testScopeDoesNotPromoteLetterReviewerToModerator() throws {
        let access = try JSONDecoder().decode(Capabilities.self, from: Data(#"""
        {"platformRole":"USER","grants":[{"id":20,"role":"LETTER_REVIEWER","roleLabel":"表白墙审核员","scopeId":8,"scopeName":"本校","expiresAt":"2026-08-11T12:40:00+08:00","active":true}],
        "capabilities":[{"capability":"letter.review","scopes":["SCHOOL:8"]}]}
        """#.utf8))
        XCTAssertTrue(access.atSchool("letter.review", 8))
        XCTAssertFalse(access.atSchool("letter.review", 9))
        XCTAssertFalse(access.atSchool("student.verify", 8))
        XCTAssertFalse(access.canHandleReports)
        let grant = try XCTUnwrap(access.grants?.first)
        XCTAssertTrue(grant.current(at: try XCTUnwrap(ActivityTime.parse("2026-08-11T12:39:59+08:00"))))
        XCTAssertFalse(grant.current(at: try XCTUnwrap(ActivityTime.parse("2026-08-11T12:40:00+08:00"))))
    }

    func testLeaseReadsOnlyHeldUnexpiredBody() throws {
        func row(_ state: String) throws -> ReviewLetter {
            let raw = #"{"id":81,"version":4,"state":"\#(state)","submittedAt":"2026-08-11T12:20:00+08:00","holdUntil":"2026-08-11T12:40:00+08:00","content":"来自校内","tags":["表白墙","相遇"]}"#
            return try JSONDecoder().decode(ReviewLetter.self,from: Data(raw.utf8))
        }
        let date = try XCTUnwrap(ActivityTime.parse("2026-08-11T04:39:59Z"))
        XCTAssertEqual(try row("held").read(at: date)?.stamp,"相遇")
        XCTAssertNil(try row("held").read(at: date.addingTimeInterval(1)))
        XCTAssertNil(try row("waiting").read(at: date))
        XCTAssertNil(try row("done").read(at: date))
    }

    func testStudentRolesAndReasons() {
        for key in ["LETTER_REVIEWER","STUDENT_UNION","COLLEGE_UNION","CLUB_LEAD","MAJOR_REP"] {
            XCTAssertNotNil(CommunityRole(rawValue:key))
        }
        XCTAssertEqual(LetterReturn.allCases.count,4)
        XCTAssertNil(LetterReturn(rawValue:"custom"))
    }
}
