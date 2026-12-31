import XCTest
@testable import UniPOCore

final class StudentTeamTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type,from:Data(json.utf8))
    }

    func testPendingInvitationDoesNotOpenDeskAndConsentIsScoped() throws {
        let old = try decode(Capabilities.self,#"{"platformRole":"USER","capabilities":[]}"#)
        XCTAssertFalse(old.hasDesk)
        let invitation = try decode(Capabilities.self,#"{"platformRole":"USER","capabilities":[],"positionInvites":1,"teams":[]}"#)
        XCTAssertFalse(invitation.hasDesk)
        XCTAssertEqual(invitation.positionInvites,1)
        let accepted = try decode(Capabilities.self,#"""
        {"platformRole":"USER","capabilities":[],"positionInvites":1,"teams":[
          {"id":11,"name":"设计学院学生会","role":"COLLEGE_UNION","scopeType":"COLLEGE","scopeId":9,"schoolId":6,
           "position":"现场值班","leader":false,"powers":["CHECKIN"],"expiresAt":"2099-10-11T08:00:00+08:00","needsAcceptance":true}]}
        """#)
        XCTAssertTrue(accepted.hasDesk)
        XCTAssertEqual(accepted.deskTitle,"现场值班")
        XCTAssertEqual(accepted.workTitle,"组织工作台")
        XCTAssertFalse(accepted.canHandleReports)
        XCTAssertFalse(accepted.has("activity.publish"))
        let duty = try XCTUnwrap(accepted.currentTeams.first)
        XCTAssertTrue(duty.allows(.checkin))
        XCTAssertFalse(duty.allows(.publish))
        XCTAssertEqual(duty.organization.kind,"院学生会")
        let end = try XCTUnwrap(ActivityTime.parse(duty.expiresAt))
        XCTAssertFalse(duty.allows(.checkin,at:end))
    }

    func testUnknownPowerOrIncorrectScopeNeverOpensDesk() throws {
        let json = #"""
        {"platformRole":"USER","capabilities":[],"teams":[
            {"id":11,"name":"社团","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":9,"schoolId":6,
             "position":"值班","leader":true,"powers":["ROSTER"],"expiresAt":"2099-01-01T00:00:00+08:00","needsAcceptance":false},
            {"id":12,"name":"新组织","role":"STUDENT_UNION","scopeType":"SCHOOL","scopeId":6,"schoolId":6,
             "position":"值班","leader":false,"powers":["FUTURE"],"expiresAt":"2099-01-01T00:00:00+08:00","needsAcceptance":false}]}
        """#
        XCTAssertFalse(try decode(Capabilities.self,json).hasDesk)
    }

    func testDeskScopeDropsExpiredOrCrossSchoolPositionsWithoutRemovingOtherRights() throws {
        let json = #"""
        {"platformRole":"USER","capabilities":[{"capability":"letter.review","scopes":["SCHOOL:6"]}],"teams":[
            {"id":11,"name":"社团","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":6,"schoolId":6,
             "position":"整理名单","leader":false,"powers":["ROSTER"],"expiresAt":"2099-01-01T00:00:00+08:00","needsAcceptance":false},
            {"id":12,"name":"社团","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":9,"schoolId":9,
             "position":"签到值班","leader":false,"powers":["CHECKIN"],"expiresAt":"2099-01-02T00:00:00+08:00","needsAcceptance":false}]}
        """#
        let all = try decode(Capabilities.self,json)
        let current = all.withCurrentTeams(atSchool:6)
        let until = try XCTUnwrap(current.nextTeamExpiry)
        XCTAssertEqual(current.teams?.map(\.id),[11])
        XCTAssertEqual(all.withCurrentTeams(atSchool:9).teams?.map(\.id),[12])
        XCTAssertEqual(all.withCurrentTeams(atSchool:nil).teams?.count,0)
        let ended = current.withCurrentTeams(atSchool:6,at:until)
        XCTAssertNil(ended.nextTeamExpiry)
        XCTAssertTrue(ended.hasDesk)
        XCTAssertTrue(ended.atSchool("letter.review",6))
        XCTAssertFalse(ended.atSchool("letter.review",9))
    }

    func testRemovingRosterAlsoRemovesBothDependentOperations() {
        var picked = StudentPower.selecting(.review,on:true,in:[.checkin])
        XCTAssertEqual(picked,[.checkin,.roster,.review])
        picked = StudentPower.selecting(.disqualify,on:true,in:picked)
        XCTAssertEqual(picked,[.checkin,.roster,.review,.disqualify])
        XCTAssertEqual(StudentPower.selecting(.roster,on:false,in:picked),[.checkin])
        XCTAssertEqual(StudentPower.describe(["ROSTER","UNKNOWN","PUBLISH"]),"发布活动、查看报名名单")
    }

    func testBothVersionsTravelWithAnAcceptance() throws {
        let json = #"""
        {"id":81,"teamId":11,"teamName":"社团","positionId":4,"title":"活动策划",
         "uid":"QY101","nickname":"同学","leaderName":"负责人","state":"ACTIVE",
         "offered":["ROSTER","REVIEW"],"powers":["ROSTER"],"reason":"整理名单",
         "createdAt":"2026-01-01T00:00:00+08:00","expiresAt":"2099-01-01T00:00:00+08:00",
         "version":3,"positionVersion":7,"needsAcceptance":true}
        """#
        let seat = try decode(TeamAppointment.self,json)
        XCTAssertTrue(seat.canConfirm)
        XCTAssertEqual(seat.additions,["REVIEW"])
        let command = seat.command(.accept,reason:"不应携带的内容")
        XCTAssertEqual(command["action"] as? String,"ACCEPT")
        XCTAssertEqual(command["version"] as? Int,3)
        XCTAssertEqual(command["positionVersion"] as? Int,7)
        XCTAssertNil(command["reason"])
        let unknown = try decode(TeamAppointment.self,json.replacingOccurrences(of:"REVIEW",with:"FUTURE"))
        XCTAssertFalse(unknown.canConfirm)
        XCTAssertFalse(unknown.permits(.accept,viewer:"QY101",managing:false))
        XCTAssertTrue(seat.permits(.accept,viewer:"QY101",managing:false))
        XCTAssertFalse(seat.permits(.accept,viewer:"QY999",managing:false))
        XCTAssertFalse(seat.permits(.revoke,viewer:"QY101",managing:true))
        XCTAssertTrue(seat.permits(.revoke,viewer:"QY920",managing:true))
        XCTAssertTrue(seat.permits(.leave,viewer:"QY101",managing:false))
        XCTAssertFalse(seat.permits(.decline,viewer:"QY101",managing:false))
        let pending = try decode(TeamAppointment.self,json.replacingOccurrences(of:"ACTIVE",with:"INVITED"))
        XCTAssertTrue(pending.permits(.decline,viewer:"QY101",managing:false))
        XCTAssertFalse(pending.permits(.leave,viewer:"QY101",managing:false))
        let end = try XCTUnwrap(ActivityTime.parse(pending.expiresAt))
        XCTAssertFalse(pending.permits(.accept,viewer:"QY101",managing:false,at:end))
        XCTAssertFalse(pending.permits(.revoke,viewer:"QY920",managing:true,at:end))
    }

    func testDisqualificationNeedsCurrentRosterAndRecusal() throws {
        let json = #"""
        {"items":[{"registrationId":11,"uid":"QY101","nickname":"同学","status":"REGISTERED",
            "rewardXpGranted":0,"rewardCoinsGranted":0,"revocable":false,"eligibilityVersion":7,"mine":false}],
         "hasMore":false,"registeredCount":1,"waitlistCount":0,"pendingCount":0,"checkedInCount":0,
         "canManage":false,"teamPowers":["ROSTER","DISQUALIFY"],"beforeStart":true}
        """#
        var page = try decode(ActivityRosterPage.self,json)
        var row = try XCTUnwrap(page.items.first)
        XCTAssertTrue(page.canDisqualify(row))
        XCTAssertFalse(page.allows(.review))
        row.mine = true
        XCTAssertFalse(page.canDisqualify(row))
        row.mine = nil
        XCTAssertFalse(page.canDisqualify(row))
        row.mine = false
        page.beforeStart = false
        XCTAssertFalse(page.canDisqualify(row))
        page.beforeStart = true
        row.eligibilityVersion = nil
        XCTAssertFalse(page.canDisqualify(row))
        let checked = try decode(ActivityRosterPage.self,json.replacingOccurrences(of:#""mine":false"#,with:#""mine":false,"checkedInAt":"2026-01-01T00:00:00+08:00""#))
        XCTAssertFalse(checked.canDisqualify(checked.items[0]))
    }

    func testTeamPublishNeverSendsArbitraryNameOrRewards() {
        var input = CreateActivityInput()
        input.organizerName = "自填名称"
        input.rewardXp = 15; input.rewardCoins = 30
        XCTAssertEqual(input.body["organizerName"] as? String,"自填名称")
        XCTAssertNil(input.body["teamId"])
        input.teamId = 11
        XCTAssertNil(input.body["organizerName"])
        XCTAssertEqual(input.body["teamId"] as? Int64,11)
        XCTAssertEqual(input.body["rewardXp"] as? Int,0)
        XCTAssertEqual(input.body["rewardCoins"] as? Int,0)
    }
}
