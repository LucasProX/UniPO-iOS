import Foundation
import XCTest
@testable import UniPOCore

final class RoomCandidatesTests: XCTestCase {
    func testInviteIsOnlyAvailableWhenReady() throws {
        for state in ["READY","INVITED","APPLIED","ACTIVE","UNAVAILABLE","FUTURE_ROLE"] {
            let raw = #"{"id":42,"uid":"11223344","nickname":"小岑","state":"\#(state)"}"#
            let item = try JSONDecoder().decode(RoomCandidate.self, from:Data(raw.utf8))
            XCTAssertEqual(item.canInvite,state == "READY")
            XCTAssertFalse(item.afterInvitation.canInvite)
            XCTAssertEqual(item.afterInvitation.actionTitle,"已邀请")
            XCTAssertEqual(item.afterInvitation.id,item.id)
            XCTAssertEqual(item.afterInvitation.uid,item.uid)
        }
    }
}
