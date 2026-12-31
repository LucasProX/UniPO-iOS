import Foundation
import XCTest
@testable import UniPOCore

final class DeskLoadsTests: XCTestCase {
    private func parse<T: Decodable>(_ data: String) throws -> T {
        try JSONDecoder().decode(T.self,from: Data(data.utf8))
    }

    func testHeldLettersTakePriorityOverEverything() throws {
        let letters: LetterLoad = try parse(#"{"held":1,"waiting":23,"handled":5,"firstDeadline":"2026-12-29T15:46:00+08:00"}"#)
        let roles: IdentityLoad = try parse(#"{"pending":1,"active":43,"expiring":2}"#)
        XCTAssertEqual(letters.tray,.held)
        XCTAssertEqual(DeskLoads(letters:letters,identities:roles).primary,.letters(.held))
        XCTAssertEqual(roles.mode,"pending")
        XCTAssertNil(DeskLoads().primary)
    }

    func testUpcomingHandoverAndOnsitePriority() throws {
        let roles: IdentityLoad = try parse(#"{"pending":0,"active":12,"expiring":1}"#)
        let open: OrganizerLoad = try parse(#"{"upcoming":1,"pending":2,"items":[{"id":13,"title":"迎新","startsAt":"2026-12-29T16:00:00+08:00","endsAt":"2026-12-29T17:00:00+08:00","registered":12,"waiting":0,"pending":2,"checkinOpen":true}]}"#)
        XCTAssertEqual(DeskLoads(identities:roles).primary,.applications("expiring"))
        XCTAssertEqual(DeskLoads(identities:roles,events:open).primary?.id,"event-13")
        XCTAssertEqual(open.items.first?.callToAction,"签到码")
        let empty: OrganizerLoad = try parse(#"{"upcoming":0,"pending":0,"items":[]}"#)
        XCTAssertEqual(DeskLoads(events:empty).primary,.publish)
    }

    func testJobTitleAndScope() throws {
        let letter: Capabilities = try parse(#"{"platformRole":"USER","grants":[{"id":1,"role":"LETTER_REVIEWER","roleLabel":"审核员","active":true}],"capabilities":[{"capability":"letter.review","scopes":["SCHOOL:123"]}]}"#)
        XCTAssertEqual(letter.workTitle,"表白墙工作台")
        XCTAssertTrue(letter.atSchool("letter.review",123))
        XCTAssertFalse(letter.atSchool("letter.review",125))
        XCTAssertFalse(letter.atSchool("student.verify",123))
        let club: Capabilities = try parse(#"{"platformRole":"USER","grants":[{"id":2,"role":"CLUB_LEAD","roleLabel":"社团会长","active":true,"expiresAt":"2020-10-09T14:00:00+08:00"}],"capabilities":[]}"#)
        XCTAssertFalse(club.hasDesk)
        XCTAssertNotEqual(club.workTitle,"社团工作台")
    }
}
