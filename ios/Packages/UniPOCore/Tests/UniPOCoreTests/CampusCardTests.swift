import Foundation
import XCTest
@testable import UniPOCore

final class CampusCardTests: XCTestCase {
    private let realm = "0123456789abcdef"

    func testAndroidOutgoingCardAndDestinations() throws {
        let text = "【圈内话题】周三摄影\nunipo://card/0123456789abcdef/circle/18/topic/21"
        let card = try XCTUnwrap(CampusCard(message: text, space: realm))
        XCTAssertEqual(card.target, .discussion(18, 21))
        XCTAssertEqual(card.title, "周三摄影")
        XCTAssertEqual(card.message, text)
        XCTAssertNil(CampusCard(message: text.replacingOccurrences(of:"圈内话题",with:"校内通知"), space:realm))
        XCTAssertNil(CampusCard(message:text,space:"sample"))
        XCTAssertNil(CampusCard(message:text + "\n",space:realm))
        for route: CampusLink in [.guide("cet4"),.market(2),.channel(1),.entry(18),.post(100),
                                  .activity(9),.practice("software-1"),.bulletin("4a5e6f70-d123-4a0b-bef4-123456789abc")] {
            let item = try XCTUnwrap(CampusCard(target:route,title:" \n周三\t\u{202E}去吗？",space:realm))
            XCTAssertEqual(item.title,"周三 去吗？")
            XCTAssertEqual(CampusCard(message:item.message,space:realm)?.target,route)
        }
    }

    func testNoActionsOrServiceChanges() {
        for path in ["market/3/meetings","tools/scan","post/01","post/1?x","post/1#abc",
                     "checkin?activity=44&token=abcdefghijklmnopqrstuv","https://example.com","entry/2/delete"] {
            XCTAssertNil(CampusCard.resolve("unipo://card/\(realm)/" + path,space:realm))
        }
        XCTAssertNil(CampusCard(target:.meetings(3),title:"私有",space:realm))
        XCTAssertEqual(CampusCard.origin(URL(string:"https://Uni.example:443/api/v1")!),"https://uni.example")
        XCTAssertEqual(CampusCard.origin(URL(string:"https://Uni.example:8443/api/v1")!),"https://uni.example:8443")
    }
}
