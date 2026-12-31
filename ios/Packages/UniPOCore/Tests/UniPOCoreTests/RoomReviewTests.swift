import Foundation
import XCTest
@testable import UniPOCore

final class RoomReviewTests: XCTestCase {
    func testOnlyCurrentStaffInAnApprovalRoomCanOpenTheReviewQueue() throws {
        for role in ["OWNER", "ADMIN"] {
            let info = try CampusGroupTests.info(role)
            XCTAssertTrue(info.canOpenApplications(viewer: 50))
            XCTAssertEqual(info.canOpenProfileEditor(viewer: 50), role == "OWNER")
            XCTAssertFalse(info.canOpenProfileEditor(viewer: 51))
            XCTAssertFalse(info.canOpenApplications(viewer: nil))
            XCTAssertFalse(info.canOpenApplications(viewer: 0))
            XCTAssertFalse(info.canOpenApplications(viewer: 51))
            XCTAssertFalse(try CampusGroupTests.info(role, invite: true).canOpenApplications(viewer: 50))
        }
        for role in ["MEMBER", "APPLIED", "INVITED", "NONE"] {
            XCTAssertFalse(try CampusGroupTests.info(role).canOpenApplications(viewer: 50))
        }
    }

    func testMutedRefreshCannotUpgradeTheVersionShownToTheOwner() throws {
        let opened = try CampusGroupTests.info("OWNER").room
        let updated = try CampusGroupTests.info("OWNER",unread:0)
        XCTAssertTrue(updated.permitsProfileEdit(from:opened,viewer:50))
        XCTAssertFalse(updated.permitsProfileEdit(from:opened,viewer:51))
        XCTAssertFalse(updated.permitsProfileEdit(from:opened,viewer:nil))
        for invalid in [try CampusGroupTests.info("OWNER",version:9), try CampusGroupTests.info("OWNER",id:98),
                        try CampusGroupTests.info("OWNER",invite:true), try CampusGroupTests.info("ADMIN")] {
            XCTAssertFalse(invalid.permitsProfileEdit(from:opened,viewer:50))
        }
    }

    private func target(_ role: String = "APPLIED", id: Int64 = 90, version: Int = 2) throws -> RoomPerson {
        var raw = CampusGroupTests.person(role)
        raw["id"] = id
        raw["uid"] = "student-B"
        raw["version"] = version
        return try JSONDecoder().decode(RoomPerson.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    func testReviewShortcutRequiresApprovalModeAndPendingWorkForStaff() throws {
        func room(_ role: String, pending: Int = 2, mode: String = "APPROVAL") throws -> CampusRoom {
            let json: [String:Any] = ["id":99,"title":"阅读夜校","theme":"CAT","entryMode":mode,
                "memberCount":14,"role":role,"favorite":false,"quiet":true,"unread":3,"mentioned":false,
                "noticePending":false,"pendingRequests":pending,"updatedAt":"2026-12-21T09:15:00+08:00",
                "version":8,"membershipVersion":7]
            return try JSONDecoder().decode(CampusRoom.self,from:JSONSerialization.data(withJSONObject:json))
        }
        for role in ["ADMIN","OWNER"] {
            XCTAssertTrue(try room(role).hasPendingApplications)
            XCTAssertFalse(try room(role,pending:0).hasPendingApplications)
            XCTAssertFalse(try room(role,mode:"INVITE").hasPendingApplications)
        }
        for role in ["MEMBER","NONE","INVITED","APPLIED"] {
            XCTAssertFalse(try room(role).hasPendingApplications)
        }
    }

    func testOnlyCurrentStaffCanDecideOnAnotherStudentsCurrentRequest() throws {
        let request = try target()
        for role in ["ADMIN", "OWNER"] {
            let detail = try CampusGroupTests.info(role)
            XCTAssertTrue(detail.canReviewApplication(request,viewer:50))
            XCTAssertFalse(detail.canReviewApplication(request,viewer:nil))
            XCTAssertFalse(detail.canReviewApplication(request,viewer:51))
            XCTAssertFalse(detail.canReviewApplication(try target(id:50),viewer:50))
            XCTAssertFalse(detail.canReviewApplication(try target(version:0),viewer:50))
            for state in ["NONE","MEMBER","INVITED","OWNER","ADMIN"] {
                XCTAssertFalse(detail.canReviewApplication(try target(state),viewer:50))
            }
        }
        XCTAssertFalse(try CampusGroupTests.info().canReviewApplication(request,viewer:50))
        XCTAssertFalse(try CampusGroupTests.info("ADMIN",invite:true).canReviewApplication(request,viewer:50))
    }

    func testRosterSearchUsesUTF16LimitAndPreservesTheCompleteName() throws {
        let full = String(repeating:"📚",count:24)
        XCTAssertEqual(try RoomPerson.rosterQuery(" " + full + " "),full)
        XCTAssertEqual(try RoomPerson.rosterQuery(" 王小明 "),"王小明")
        XCTAssertEqual(try RoomPerson.rosterQuery("  "),"")
        for invalid in [full+"书", "昵称\n新行", "前\u{202e}后", "甲\t乙", "甲\u{2067}乙"] {
            XCTAssertThrowsError(try RoomPerson.rosterQuery(invalid))
        }
    }

    @MainActor func testReviewingAnUnreadRoomNeverRequestsHistoryOrAdvancesReceipts() async throws {
        let detail = try CampusGroupTests.info("OWNER")
        let state = GroupTimeline.forReview(99) { id in
            XCTAssertEqual(id,99)
            return detail
        }
        await state.load(as:50)
        XCTAssertEqual(state.detail?.room.unread,3)
        XCTAssertTrue(state.detail?.canManage == true)
        XCTAssertTrue(state.rows.isEmpty)
        XCTAssertNil(state.cursor)
        XCTAssertFalse(state.awaitingRead(1))
        let read = await state.read(visible:1,foreground:true)
        XCTAssertFalse(read)
        await state.load(as:51)
        XCTAssertNil(state.detail)
        XCTAssertNotNil(state.issue)
    }

    @MainActor func testReviewRejectsWrongGroupAndClearsRevokedAuthority() async throws {
        actor Replies {
            var fresh = true
            func next() throws -> RoomDetail {
                defer { fresh = false }
                return try CampusGroupTests.info(fresh ? "ADMIN" : "MEMBER")
            }
        }
        let replies = Replies()
        let review = GroupTimeline.forReview(99) { _ in try await replies.next() }
        await review.load(as:50)
        XCTAssertTrue(review.detail?.canManage == true)
        await review.load(as:50)
        XCTAssertTrue(review.detail?.canManage == false)
        let wrong = GroupTimeline.forReview(123) { _ in try CampusGroupTests.info("OWNER") }
        await wrong.load(as:50)
        XCTAssertNil(wrong.detail)
        XCTAssertNotNil(wrong.issue)
    }
}
