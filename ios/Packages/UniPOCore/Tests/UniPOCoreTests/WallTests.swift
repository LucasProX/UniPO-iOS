import Foundation
import XCTest
@testable import UniPOCore

final class WallTests: XCTestCase {
    private let now = ActivityTime.parse("2026-11-21T21:11:41+08:00")!

    func testDraftRestoresAndOnlyServerInputIsSent() throws {
        var meeting = try XCTUnwrap(WallInput.make(tag: "找搭子", now: now))
        XCTAssertEqual(ActivityTime.iso(meeting.moment), "2026-11-22T19:00:00+08:00")
        XCTAssertNotNil(meeting.issue(now: now))
        meeting.place = "  图书馆一楼 "
        meeting.capacity = 2
        XCTAssertNil(meeting.issue(now: now))
        let draft = ComposeDraft(board: "school", title: "", content: "", tags: ["找搭子"], images: [], link: nil, wall: meeting)
        let data = try JSONEncoder().encode(draft)
        XCTAssertEqual(try JSONDecoder().decode(ComposeDraft.self, from: data), draft)
        XCTAssertEqual(Set(meeting.body.keys), Set(["place","category","kind","capacity","moment"]))
        XCTAssertEqual(meeting.body["place"] as? String, "图书馆一楼")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(meeting.body))
        let ask = try XCTUnwrap(WallInput.make(tag: "求助"))
        XCTAssertEqual(Set(ask.body.keys), ["kind"])
        XCTAssertNil(WallInput.make(tag: "日常"))
        let old = Data(#"{"board":"school","title":"","content":"hello","tags":[],"images":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(ComposeDraft.self, from: old).wall)
    }

    func testPrivacyTimingAndLimits() throws {
        var meeting = try XCTUnwrap(WallInput.make(tag: "找搭子", now: now))
        meeting.place = "东区操场"
        meeting.moment = now.addingTimeInterval(10)
        XCTAssertNotNil(meeting.issue(now: now))
        meeting.moment = now.addingTimeInterval(600)
        meeting.capacity = 21
        XCTAssertNotNil(meeting.issue(now: now))
        meeting.capacity = 20
        XCTAssertNil(meeting.issue(now: now))
        for place in ["公寓 308", "学号 123", "手机号 130-5555-0000", "name@test.cn", "https://a.cn"] {
            meeting.place = place
            XCTAssertNotNil(meeting.issue(now: now), place)
            XCTAssertNotNil(WallInput.privacyWarning(tags: ["表白墙"], text: [place]))
        }
        var item = try XCTUnwrap(WallInput.make(tag: "失物招领", found: true, now: now))
        item.place = "三教 308"
        XCTAssertNil(item.issue(now: now))
        XCTAssertEqual(item.kind, "FOUND")
        XCTAssertNil(item.body["capacity"])
        item.moment = now.addingTimeInterval(301)
        XCTAssertNotNil(item.issue(now: now))
        item.moment = now.addingTimeInterval(-91 * 86400)
        XCTAssertNotNil(item.issue(now: now))
    }

    func testMembershipTakesPriorityAndExpirationWins() throws {
        let data = Data(#"{"wall":{"kind":"BUDDY","category":"自习","moment":"2026-11-22T10:00:00+08:00","state":"OPEN","capacity":1,"joined":1,"waiting":1,"version":9},"membership":"WAITING","position":1,"roster":[]}"#.utf8)
        let t = try JSONDecoder().decode(WallTeam.self, from: data)
        XCTAssertTrue(t.onList)
        XCTAssertEqual(t.wall.label(now: now), "可候补")
        XCTAssertEqual(t.wall.label(member: t.membership, now: now), "候补中")
        XCTAssertEqual(t.wall.label(member: "HOST", now: now), "已约齐")
        XCTAssertEqual(t.wall.label(member: "GOING", now: now), "已加入")
        XCTAssertEqual(t.wall.state(at: try XCTUnwrap(t.wall.start)), "OVER")
        XCTAssertEqual(t.wall.label(member: "GOING", now: now.addingTimeInterval(86400)), "已过集合时间")
    }
}
