import Foundation
import XCTest
@testable import UniPOCore

final class CommunityTests: XCTestCase {
    func testNativeRouteAllowList() throws {
        func route(_ input: String) -> CampusLink? {
            URL(string: input).flatMap(CampusLink.init(url:))
        }
        XCTAssertEqual(route("unipo://market/42"), .market(42))
        XCTAssertEqual(route("unipo://circle/4/topic/25"), .discussion(4, 25))
        XCTAssertEqual(route("unipo://guide/cet-4"), .guide("cet-4"))
        for input in ["unipo://market/0", "unipo://market/4/sold", "unipo://market/4?price=97",
                      "unipo://user:ab@market/4", "unipo://market/4#id", "unipo://guide/a%2Fb",
                      "unipo://circle/1/topic/-2", "https://market/2", "unipo://market/999999999999999999999"] {
            XCTAssertNil(route(input), input)
        }
    }

    func testCentsAreExactAndRejectAmbiguousInput() {
        XCTAssertEqual(CampusMoney.cents("0"), 0)
        XCTAssertEqual(CampusMoney.price(0), "免费送")
        XCTAssertEqual(CampusMoney.cents(" 130.50 "), 13050)
        for cents in [0, 1, 12, 20, 101, 1290, 21011, 10_000_000] {
            XCTAssertEqual(CampusMoney.cents(CampusMoney.amount(cents)), cents)
        }
        for attempt in ["", "+5", "1e2", "12.", ".12", "-3.50", "0.001", "1,800", "100000.01", "１２"] {
            XCTAssertNil(CampusMoney.cents(attempt))
        }
    }

    func testMessagePriceAndIdentityAreSnapshotsAndOnlyKeyTravelsBack() throws {
        let data = Data(#"{"id":28,"conversationId":99,"senderId":8,"receiverId":1,"content":"同学好","source":{"type":"MARKET","id":561,"title":"宿舍灯","priceCents":5200}}"#.utf8)
        let message = try JSONDecoder().decode(MessageView.self, from: data)
        let origin = try XCTUnwrap(message.source)
        XCTAssertEqual(origin.intent, .market(561))
        let fields = origin.intent.attaching(to: ["content": "好的"])
        XCTAssertEqual(Set(fields.keys), ["content", "sourceId", "sourceType"])
        XCTAssertEqual(fields["sourceId"] as? Int64, 561)
        XCTAssertEqual(origin.priceCents, 5200)
        XCTAssertEqual(try JSONDecoder().decode(MessageView.self, from: JSONEncoder().encode(message)), message)
    }

    func testMeetingRepliesBelongToTheRecipientOfTheCurrentProposal() throws {
        let user: [String: Any] = ["id": 3, "uid": "abc", "nickname": "甲同学"]
        let seller: [String: Any] = ["id": 4, "uid": "xyz", "nickname": "乙同学"]
        for buying in [true, false] {
            for authorIsSeller in [true, false] {
                let row: [String: Any] = [
                    "id": 23, "itemId": 17, "title": "台灯", "priceCents": 3000, "listingCents": 3100,
                    "buyer": user, "seller": seller, "status": "REQUESTED", "selling": !buying,
                    "meetAt": "2026-11-01T12:00:00+08:00", "place": "主楼", "revision": 5,
                    "proposedBySeller": authorIsSeller
                ]
                let item = try JSONDecoder().decode(MarketMeeting.self, from: JSONSerialization.data(withJSONObject: row))
                XCTAssertEqual(item.needsReply, buying == authorIsSeller)
                XCTAssertEqual(item.peer.id, buying ? 4 : 3)
            }
        }
    }
}
