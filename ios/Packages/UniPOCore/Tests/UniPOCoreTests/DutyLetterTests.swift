import Foundation
import XCTest
@testable import UniPOCore

final class DutyLetterTests: XCTestCase {
    private let holder = UserProfile(id: 71, publicUid: "QY101", nickname: "同学", avatarUrl: nil,
                                     role: "USER", level: 1, levelTitle: nil, xp: nil, bio: nil,
                                     college: nil, major: nil, grade: nil, online: nil, schoolId: 6)
    private let grant = #"""
    {"platformRole":"USER","capabilities":[{"capability":"letter.review","scopes":["SCHOOL:6"]},
     {"capability":"report.handle","scopes":["SCHOOL:6"]}],"positionInvites":1,"grants":[
     {"id":81,"role":"LETTER_REVIEWER","roleLabel":"表白墙审核员","userUid":"QY101","active":true,
      "scopeName":"信箱","scopeId":6,"scopeType":"SCHOOL","startsAt":"2027-01-01T08:00:00+08:00",
      "expiresAt":"2027-04-01T08:00:00+08:00"}]}
    """#
    private let service = #"""
    {"platformRole":"USER","capabilities":[],"teams":[
     {"id":11,"name":"摄影社","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":6,"schoolId":6,
      "position":"活动策划","leader":false,"powers":["ROSTER","REVIEW"],
      "expiresAt":"2027-04-01T08:00:00+08:00","needsAcceptance":true}]}
    """#
    private let seat = #"""
    {"id":51,"teamId":11,"teamName":"摄影社","positionId":4,"title":"活动策划",
     "uid":"QY101","nickname":"同学","leaderName":"负责人","state":"ACTIVE",
     "offered":["ROSTER","REVIEW"],"powers":["ROSTER"],"reason":"整理名单",
     "createdAt":"2026-12-15T08:00:00+08:00","expiresAt":"2027-03-01T08:00:00+08:00",
     "version":3,"positionVersion":7,"needsAcceptance":true}
    """#

    private func issue(_ access: String, seats: [String] = [],
                       date: String = "2027-01-01T08:00:00+08:00") throws -> [DutyLetter] {
        let decoder = JSONDecoder()
        let rights = try decoder.decode(Capabilities.self, from: Data(access.utf8))
        let assignments = try seats.map { try decoder.decode(TeamAppointment.self, from: Data($0.utf8)) }
        return DutyLetter.issued(to: holder, access: rights, appointments: assignments,
                                 at: try XCTUnwrap(ActivityTime.parse(date)))
    }

    func testGrantRequiresEffectiveTermHolderAndScopedCapability() throws {
        let letter = try XCTUnwrap(issue(grant).first)
        XCTAssertEqual(letter.position, "表白墙审核员")
        XCTAssertEqual(letter.responsibilities, ["领取来信，审阅、退回或转交复核"])
        XCTAssertTrue(try issue(grant, date: "2027-01-01T07:59:59+08:00").isEmpty)
        XCTAssertTrue(try issue(grant, date: "2027-04-01T08:00:00+08:00").isEmpty)
        for (old, new) in [
            ("QY101", "QY102"), ("letter.review", "future.review"), ("SCHOOL:6", "SCHOOL:7"),
            (#""active":true"#, #""active":false"#), (#""scopeId":6"#, #""scopeId":7"#),
            (#""active":true"#, #""active":true,"revokedAt":"2026-12-31T08:00:00+08:00""#)
        ] {
            XCTAssertTrue(try issue(grant.replacingOccurrences(of: old, with: new)).isEmpty)
        }
    }

    func testAcceptedDutiesNeverIncludePendingExpansionOrAnotherAppointment() throws {
        XCTAssertTrue(try issue(service).isEmpty)
        let letter = try XCTUnwrap(issue(service, seats: [seat]).first)
        XCTAssertEqual(letter.responsibilities, ["查看报名名单"])
        XCTAssertEqual(letter.expiration, ActivityTime.parse("2027-03-01T08:00:00+08:00"))
        XCTAssertTrue(try issue(service, seats: [seat], date: "2027-03-01T08:00:00+08:00").isEmpty)
        for (key, replacement) in [("QY101", "QY102"), ("ACTIVE", "INVITED"), ("活动策划", "值班")] {
            XCTAssertTrue(try issue(service, seats: [seat.replacingOccurrences(of: key, with: replacement)]).isEmpty)
        }
        let expanded = seat.replacingOccurrences(of: #""powers":["ROSTER"]"#, with: #""powers":["ROSTER","REVIEW"]"#)
        let next = try XCTUnwrap(issue(service, seats: [expanded]).first)
        XCTAssertNotEqual(letter.id, next.id)
        XCTAssertEqual(next.responsibilities, ["查看报名名单", "审核报名"])
    }

    @MainActor func testReadReceiptsBelongToAccountSchoolServiceAndTerm() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = PrivateNotebook(folder: folder)
        let owner = PrivateNotebook.Space(owner: 71, school: 6)
        let letter = try XCTUnwrap(issue(grant).first)
        try letter.acknowledge(in: owner, using: notes)
        try letter.acknowledge(in: owner, using: notes)
        let read = try DutyLetter.read(in: owner, using: notes)
        XCTAssertEqual(read, [letter.id])
        let later = grant.replacingOccurrences(of: "2027-04-01", with: "2027-09-01")
        XCTAssertFalse(read.contains(try XCTUnwrap(issue(later).first).id))
        let other = try XCTUnwrap(URL(string: "https://separate.invalid/api/v1"))
        for space in [PrivateNotebook.Space(owner: 72, school: 6), .init(owner: 71, school: 7),
                      .init(owner: 71, school: 6, server: other)] {
            XCTAssertTrue(try DutyLetter.read(in: space, using: notes).isEmpty)
        }
    }
}
