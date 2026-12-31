import Foundation
import XCTest
@testable import UniPOCore

final class LetterTests: XCTestCase {
    func testLegacyTitleAndMood() {
        XCTAssertEqual(LetterStamp.stamp(in: ["表白墙"]), .heart)
        XCTAssertEqual(LetterStamp.stamp(in: ["表白墙", "课后", "祝福"]), .heart)
        XCTAssertEqual(LetterStamp.stamp(in: ["表白墙", "感谢", "社团"]), .thanks)
        XCTAssertEqual(LetterStamp.wish.tags(replacing: ["表白墙", "相遇", "诗歌"]), ["表白墙", "祝福", "诗歌"])
        XCTAssertEqual(LetterStamp.heading(for: " \n"), "写给读到这里的你")
        for prefix in ["致", "给", "写给"] {
            XCTAssertEqual(LetterStamp.heading(for: "  \(prefix)合唱时的邻座  "), "\(prefix)合唱时的邻座")
        }
        XCTAssertEqual(LetterStamp.heading(for: "合唱时的邻座"), "致 合唱时的邻座")
        XCTAssertEqual(Set(LetterStamp.allCases.map(\.art)).count, 4)
    }

    func testMessageOriginBeforeAndAfterUpgrade() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(MessageSource.self, from: Data(#"{"type":"POST","id":91,"title":"致同桌"}"#.utf8))
        let current = try decoder.decode(MessageSource.self, from: Data(#"{"type":"POST","id":91,"title":"致同桌","postKind":"LETTER"}"#.utf8))
        XCTAssertEqual(old.label, "校园动态")
        XCTAssertEqual(current.label, "校园来信")
        XCTAssertEqual(old.intent, current.intent)
    }

    func testLetterPaging() throws {
        let wire = #"{"items":[{"id":104,"board":"school","title":"散场后","content":"散场后才发现","tags":["表白墙","相遇"],"author":{"id":2,"uid":"student2","nickname":"小满同学","role":"student","level":1}}],"nextCursor":"42","hasMore":true,"limit":1}"#
        let data = try JSONDecoder().decode(CommunityPage<PostView>.self, from: Data(wire.utf8))
        let row = try XCTUnwrap(data.items.first)
        XCTAssertTrue(row.isLetter)
        XCTAssertEqual(row.letterHeading, "写给读到这里的你")
        XCTAssertEqual(row.stamp, .meet)
        XCTAssertEqual(data.nextCursor, "42")
    }
}
