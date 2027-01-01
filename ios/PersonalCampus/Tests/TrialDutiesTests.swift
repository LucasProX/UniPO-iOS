import Foundation
import XCTest
@testable import UniPOCore

final class TrialDutiesTests: XCTestCase {
    private struct Outcome: Decodable { let state: String }
    private let c = TrialCampus(directory: nil)
    private var token = ""

    private func select(_ user: Int64) throws { token = try c.activate(user).token }

    private func runRoute<T: Decodable>(_ path: String, _ method: String = "GET", _ form: TrialRow = [:],
                                        query: [String:String] = [:], as type: T.Type = T.self) throws -> T {
        let args = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try c.perform(TrialRequest(path, method, args, form), token: token, as: type)
    }

    private func rights() throws -> Capabilities { try runRoute("users/me/capabilities") }
    private func appointment() throws -> TeamAppointment {
        let page: TeamPage<TeamAppointment> = try runRoute("governance/teams/appointments")
        return try XCTUnwrap(page.items.first)
    }
    private func respond(_ seat: TeamAppointment, _ action: TeamAppointment.Decision) throws {
        let _: TeamChange = try runRoute("governance/teams/appointments/\(seat.id)", "POST",
                                        seat.command(action, reason: "本次活动已经交接"))
    }

    func testTermPowersRequireAcceptanceAndRevokeAcrossRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = TrialCampus(directory: url)
        let session = try first.activate(1)
        let before: Capabilities = try first.perform(TrialRequest("users/me/capabilities"), token: session.token)
        XCTAssertFalse(before.hasDesk)
        XCTAssertEqual(before.positionInvites, 1)
        let list: TeamPage<TeamAppointment> = try first.perform(TrialRequest("governance/teams/appointments"), token: session.token)
        let seat = try XCTUnwrap(list.items.first)
        let request = TrialRequest("governance/teams/appointments/\(seat.id)", "POST", [], seat.command(.accept, reason: nil))
        let receipt: TeamChange = try first.perform(request, token: session.token)
        XCTAssertEqual(receipt.state, "ACTIVE")
        let second = TrialCampus(directory: url)
        let worker = try second.activate(1)
        let after: Capabilities = try second.perform(TrialRequest("users/me/capabilities"), token: worker.token)
        XCTAssertEqual(after.workTitle, "组织工作台")
        XCTAssertEqual(after.currentTeams.first?.name, "代码研习社")
        let leader = try second.activate(6)
        let listPath = "governance/teams/607/members"
        let members: TeamPage<TeamAppointment> = try second.perform(TrialRequest(listPath), token: leader.token)
        let active = try XCTUnwrap(members.items.first)
        let revoke = TrialRequest(request.path, "POST", [], active.command(.revoke, reason: "本次活动已交接"))
        let _: TeamChange = try second.perform(revoke, token: leader.token)
        let third = TrialCampus(directory: url)
        let final = try third.activate(1)
        let ended: Capabilities = try third.perform(TrialRequest("users/me/capabilities"), token: final.token)
        XCTAssertFalse(ended.hasDesk)
        XCTAssertEqual(ended.positionInvites, 0)
        XCTAssertThrowsError(try third.perform(TrialRequest("activities/702/registrations"), token: final.token, as: ActivityRosterPage.self))
    }

    func testAppointmentChangesAndRosterChecks() throws {
        try select(1)
        let original = try appointment()
        try respond(original, .accept)
        XCTAssertThrowsError(try respond(original, .accept))
        let event: ActivityView = try runRoute("activities/702")
        XCTAssertTrue(event.allows(.roster))
        XCTAssertFalse(event.allows(.checkin))
        XCTAssertFalse(event.canManage)
        let roster: ActivityRosterPage = try runRoute("activities/702/registrations")
        let pending = try XCTUnwrap(roster.items.first(where: { $0.status == "PENDING" }))
        XCTAssertTrue(roster.canReview(pending))
        let action = "activities/702/registrations/\(pending.id)/approve"
        let approved: ActivityRosterEntry = try runRoute(action, "POST", query: ["eligibilityVersion":"1"])
        XCTAssertEqual(approved.status, "REGISTERED")
        XCTAssertThrowsError(try runRoute(action, "POST", as: ActivityRosterEntry.self))
        XCTAssertThrowsError(try runRoute("governance/teams/607/positions", as: TeamPage<TeamPosition>.self))
        try select(6)
        let positions: TeamPage<TeamPosition> = try runRoute("governance/teams/607/positions")
        let job = try XCTUnwrap(positions.items.first)
        let path = "governance/teams/607/positions/\(job.id)"
        let _: TeamChange = try runRoute(path, "POST", ["title":job.title, "version":job.version, "action":"EDIT",
                                                        "powers":job.powers + ["CHECKIN"]])
        try select(1)
        let updated = try appointment()
        XCTAssertTrue(updated.active)
        XCTAssertEqual(updated.additions, ["CHECKIN"])
        XCTAssertEqual(try rights().positionInvites, 1)
        XCTAssertThrowsError(try runRoute("activities/702/checkin-code", as: ActivityOrganizerCheckin.self))
        try respond(updated, .accept)
        let code: ActivityOrganizerCheckin = try runRoute("activities/702/checkin-code")
        XCTAssertFalse(code.windowOpen)
        try select(6)
        let _: TeamChange = try runRoute(path, "POST", ["title":job.title, "version":job.version + 1, "action":"EDIT", "powers":["PUBLISH"]])
        try select(1)
        XCTAssertTrue(try rights().hasDesk)
        XCTAssertThrowsError(try runRoute("activities/702/registrations", as: ActivityRosterPage.self))
        let profile: ActivityOrganizerProfile = try runRoute("activities/organizer-profile", query: ["teamId":"607"])
        XCTAssertTrue(profile.canPublish)
        XCTAssertEqual(profile.maxRewardCoins, 0)
    }

    func testLetterClaimAndPublication() throws {
        try select(1)
        let mail: PostView = try runRoute("posts", "POST", [
            "title":"致路过图书馆的你", "content":"谢谢你为我指路。", "tags":["表白墙","感谢"], "board":"school"
        ])
        XCTAssertEqual(mail.status, "pending")
        XCTAssertThrowsError(try runRoute("governance/letters", as: DeskBatch.self))
        try select(9)
        XCTAssertFalse(try rights().canHandleReports)
        let summary: LetterLoad = try runRoute("governance/letters/summary")
        XCTAssertEqual(summary.waiting, 4)
        let batch: DeskBatch = try runRoute("governance/letters")
        let envelope = try XCTUnwrap(batch.items.first)
        XCTAssertNil(envelope.read(at: Date()))
        let raw = try XCTUnwrap(try c.duties(TrialRequest("governance/letters")) as? TrialRow)
        let publicEnvelopes = try XCTUnwrap(raw["items"] as? [TrialRow])
        XCTAssertTrue(publicEnvelopes.allSatisfy { Set($0.keys) == Set(["id","version","submittedAt","state"]) })
        let path = "governance/letters/\(envelope.id)"
        let _: Outcome = try runRoute(path, "PUT", ["version":envelope.version, "action":"CLAIM"])
        let held: DeskBatch = try runRoute("governance/letters", query:["mode":"held"])
        let picked = try XCTUnwrap(held.items.first)
        XCTAssertEqual(picked.read(at: Date())?.text, mail.content)
        XCTAssertThrowsError(try runRoute(path, "PUT", ["version":envelope.version, "action":"APPROVE"], as: Outcome.self))
        let result: Outcome = try runRoute(path, "PUT", ["version":picked.version, "action":"APPROVE"])
        XCTAssertEqual(result.state, "APPROVED")
        try select(8)
        let published: CommunityPage<PostView> = try runRoute("posts/letters")
        let found = try XCTUnwrap(published.items.first(where: { $0.id == mail.id }))
        XCTAssertEqual(found.status, "published")
        XCTAssertEqual(found.stamp, .thanks)
        XCTAssertEqual(found.title, mail.title)
    }

    private func publishNoticeAsAuthority() throws -> (String, String, BulletinDraft, BulletinDetail) {
        try select(1)
        let application: IdentityRequest = try runRoute("governance/applications","POST",[
            "role":"SCHOOL_AUTHORITY", "organization":"青岚大学教务处","statement":"考试安排与校内公告","expectedSchoolId":1
        ])
        let path = "governance/applications/\(application.id)/decide"
        let verification: TrialRow = ["action":"APPROVE", "method":"OFFICIAL_CHANNEL", "reference":"QY-EDU-51",
                                       "reason":"已核对职责与期限", "expiresAt":c.iso(86400)]
        try select(5)
        let queue: GovernancePage<IdentityRequest> = try runRoute("governance/applications",query:["mode":"pending"])
        XCTAssertFalse(queue.items.contains(where: { $0.id == application.id }))
        XCTAssertThrowsError(try runRoute(path,"POST",verification,as: IdentityRequest.self))
        try select(4)
        let _: IdentityRequest = try runRoute(path,"POST",verification)
        try select(1)
        XCTAssertEqual(try rights().workTitle,"校方工作台")
        let available: BulletinPage = try runRoute("bulletins")
        XCTAssertTrue(available.authority)
        let publisher = try XCTUnwrap(available.publishers?.first)
        var draft = BulletinDraft(schoolId: 1)
        draft.publisherGrantId = publisher.grantId
        draft.title = "实验课安排调整"
        draft.audience = "参加实验的同学"
        draft.instructions = "请核对实验课时间"
        draft.evidence = "本学期实验课程表"
        draft.sourceName = "青岚大学教务处"
        draft.sourceUrl = "https://example.org/trial"
        let notice = "bulletins/\(draft.id)"
        let first: BulletinDetail = try runRoute(notice, "PUT", draft.body)
        XCTAssertEqual(first.current.publisherName, draft.sourceName)
        XCTAssertTrue(first.current.official)
        return (path, notice, draft, first)
    }

    func testCorrectionChecksEditionAndWithdrawalEvenWithTheNewestVersionNumber() throws {
        let (_,notice,draft,first) = try publishNoticeAsAuthority()
        let path = notice + "/feedback"
        let v1 = first.current.version
        try select(8)
        let text = String(repeating:"🎓", count:200)
        XCTAssertThrowsError(try runRoute(path,"POST",["version":v1,"message":text + "!"],as:BulletinDetail.self))
        let accepted: BulletinDetail = try runRoute(path,"POST",["version":v1,"message":text])
        XCTAssertTrue(accepted.current.reported)
        XCTAssertTrue(accepted.feedback.isEmpty)
        try select(1)
        let inbox: BulletinDetail = try runRoute(notice)
        XCTAssertEqual(inbox.feedback,[text])
        var withdrawal = draft.body
        withdrawal["version"] = v1
        withdrawal["state"] = "WITHDRAWN"
        withdrawal["changeNote"] = "调整后另行通知"
        let closed: BulletinDetail = try runRoute(notice,"PUT",withdrawal)
        XCTAssertEqual(closed.current.version,v1 + 1)
        try select(8)
        for version in [v1,closed.current.version] {
            let form: TrialRow = ["version":version,"message":"这条不能发送"]
            XCTAssertThrowsError(try runRoute(path,"POST",form,as:BulletinDetail.self)) { error in
                guard case APIError.server("STATE_CONFLICT",_,409) = error else {
                    return XCTFail("撤回或改版应返回冲突，实际为 \(error)")
                }
            }
        }
        let reread: BulletinDetail = try runRoute(notice)
        XCTAssertFalse(reread.current.reported)
        try select(1)
        let final: BulletinDetail = try runRoute(notice)
        XCTAssertTrue(final.feedback.isEmpty)
    }

    func testSchoolMandateAndNoticeSignature() throws {
        let (path,notice,draft,first) = try publishNoticeAsAuthority()
        try select(8)
        let _: BulletinDetail = try runRoute(notice + "/follow", "PUT", query:["enabled":"true"])
        let progress = try first.current.recordBody(true)
        let recorded: BulletinDetail = try runRoute(notice + "/progress","PUT",progress)
        XCTAssertTrue(recorded.current.checkedEdition)
        XCTAssertThrowsError(try runRoute(notice + "/progress","PUT",progress,as: BulletinDetail.self))
        try select(4)
        let _: IdentityRequest = try runRoute(path,"POST",["action":"REVOKE","reason":"工作已交接"])
        try select(1)
        XCTAssertFalse(try rights().hasDesk)
        let current: BulletinDetail = try runRoute(notice)
        XCTAssertTrue(current.current.official)
        XCTAssertFalse(current.current.checkedEdition)
        XCTAssertFalse(current.canEdit)
        XCTAssertThrowsError(try runRoute(notice,"PUT",draft.body,as: BulletinDetail.self))
    }

    func testEventQueueCheckinAndRewards() throws {
        try select(1)
        let queued: ActivityView = try runRoute("activities/703/registrations","POST")
        XCTAssertEqual(queued.myWaitlistPosition, 1)
        try select(2)
        let _: ActivityView = try runRoute("activities/703/registrations/me","DELETE")
        try select(1)
        let promoted: ActivityView = try runRoute("activities/703")
        XCTAssertTrue(promoted.isRegistered)
        XCTAssertEqual(promoted.registeredCount, 4)
        let old = c.person(1).localID("coins")
        try select(4)
        let code: ActivityOrganizerCheckin = try runRoute("activities/708/checkin-code")
        let link = try XCTUnwrap(CheckinLink(string: code.qrPayload))
        XCTAssertEqual(link.activityID, 708)
        try select(1)
        let first: ActivityCheckinResult = try runRoute("activities/708/checkin","POST",["token":link.token])
        XCTAssertTrue(first.activity.checkedIn)
        XCTAssertFalse(first.alreadyCheckedIn)
        let again: ActivityCheckinResult = try runRoute("activities/708/checkin","POST",["code":code.code])
        XCTAssertTrue(again.alreadyCheckedIn)
        XCTAssertEqual(again.rewardCoins,0)
        XCTAssertEqual(c.person(1).localID("coins"),old + 3)
    }
}
