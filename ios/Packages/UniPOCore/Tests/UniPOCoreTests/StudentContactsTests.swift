import Foundation
import XCTest
@testable import UniPOCore

final class StudentContactsTests: XCTestCase {
    func testHiddenLevelAndRelationship() throws {
        let fixture=Data("""
        {"items":[
          {"id":1,"uid":"12345678","nickname":"繁星","major":"计算机","grade":"大一","following":true,"followedBy":true,
           "card":{"uid":"12345678","level":4,"badge":"BUD","badgeTitle":"萌芽"}},
          {"id":2,"uid":"12345679","nickname":"江树","following":false,"followedBy":true,
           "card":{"uid":"12345679","verified":{"role":"CLUB_LEAD","roleLabel":"会长","organization":"摄影社","scope":"大学","expiresAt":"2000-01-01T08:00:00+08:00"}}}
        ],"limit":40,"hasMore":true,"nextCursor":"401"}
        """.utf8)
        let result=try JSONDecoder().decode(CommunityPage<StudentContact>.self,from:fixture)
        XCTAssertEqual(result.items[0].relationship,.friends)
        XCTAssertEqual(result.items[0].subtitle,"计算机 · 大一")
        XCTAssertEqual(result.items[1].relationship,.notFollowing)
        XCTAssertEqual(result.items[1].subtitle,"ID 12345679")
        XCTAssertNil(result.items[1].card.level)
        XCTAssertEqual(result.nextCursor,"401")
    }

    func testQueryUsesSignedLongPositionsAndUtf16() throws {
        XCTAssertEqual(try StudentContact.query("  小满 \n",cursor:nil),["text":"小满"])
        XCTAssertEqual(try StudentContact.query("",cursor:"40")["cursor"],"40")
        for bad in ["0","00","-1"," 5","03","9223372036854775808",""] {
            XCTAssertThrowsError(try StudentContact.query("",cursor:bad))
        }
        XCTAssertThrowsError(try StudentContact.query(String(repeating:"🌷",count:21),cursor:nil))
        XCTAssertEqual(ContactLane.allCases.map(\.title),["互关","我关注的","关注我的"])
    }
}
