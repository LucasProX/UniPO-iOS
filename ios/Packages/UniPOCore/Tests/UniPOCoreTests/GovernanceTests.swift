import XCTest
@testable import UniPOCore

final class GovernanceTests: XCTestCase {
    func testApplicantDecodesWithoutAdminMetadata() throws {
        let json = Data(#"""
        {"items":[{"id":7,"role":"CLUB_LEAD","roleLabel":"社团负责人","organization":"社团",
         "scope":"本校","statement":"本学期负责人","status":"REVOKED","createdAt":"2026-12-28T13:00:00+08:00"}],
         "canReview":false}
        """#.utf8)
        let page = try JSONDecoder().decode(GovernancePage<IdentityRequest>.self, from: json)
        XCTAssertEqual(page.items.first?.statusText, "已撤销")
        XCTAssertNil(page.items.first?.reference)
        XCTAssertFalse(page.canReview)
    }

    func testAppealWithoutReporterOrReviewer() throws {
        let data = Data(#"{"caseId":72,"targetType":"COMMENT","status":"RESTORED","decision":"已恢复"}"#.utf8)
        let record = try JSONDecoder().decode(AppealRecord.self, from: data)
        XCTAssertEqual(record.statusText, "已恢复")
        XCTAssertEqual(record.id, 72)
    }

    func testNoPlatformPrivilegesCanBeRequested() {
        XCTAssertNil(CommunityRole(rawValue: "ADMIN"))
        XCTAssertNil(CommunityRole(rawValue: "SCHOOL_OPERATOR"))
        XCTAssertEqual(CommunityRole(rawValue: "MENTOR"), .mentor)
    }
}
