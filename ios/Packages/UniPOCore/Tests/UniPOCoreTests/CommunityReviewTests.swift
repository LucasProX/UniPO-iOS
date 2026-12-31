import Foundation
import XCTest
@testable import UniPOCore

final class CommunityReviewTests: XCTestCase {
    private let action = #"{"id":3,"objectId":1,"kind":"MARKET","title":"书单","reason":"核对","decidedAt":"2026-12-26T10:00:00+08:00","state":"AVAILABLE","canAppeal":true,"appealUntil":"2027-01-02T10:00:00+08:00"}"#
    private let flag = #"{"id":3,"objectId":1,"kind":"MARKET","reason":"核实内容","createdAt":"2026-12-24T10:00:00+08:00","status":"REMOVED","appealState":"PENDING"}"#

    func testReceiptMustOnlyContainTheViewOfOneParty() throws {
        let read = { try JSONDecoder().decode(CommunityReceipt.self, from: Data($0.utf8)) } as (String) throws -> CommunityReceipt
        guard case .action(let own) = try read("{\"action\":\(action)}") else { return XCTFail() }
        XCTAssertTrue(own.canAppeal)
        XCTAssertEqual(own.progress, "可以申诉")
        guard case .report(let filed) = try read("{\"report\":\(flag),\"action\":null}") else { return XCTFail() }
        XCTAssertEqual(filed.progress, "复核中")
        XCTAssertThrowsError(try read("{\"action\":\(action),\"report\":\(flag)}"))
        XCTAssertThrowsError(try read("{}"))
    }

    func testScopedReviewAndFormats() throws {
        let evidence = try JSONDecoder().decode(CommunityEvidence.self, from: Data("""
          {"flag":\(flag),"text":"书单","active":true,"statement":"确认","attachments":[
            {"slot":0,"displayName":"书目","type":"image/jpeg"},
            {"slot":9,"displayName":"非法编号","type":"image/jpeg"},
            {"slot":1,"displayName":"网页","type":"text/html"}]}
        """.utf8))
        XCTAssertTrue(evidence.appeal)
        XCTAssertEqual(evidence.attachments?.map(\.supported), [true, false, false])
        let reviewer = Capabilities(platformRole: "USER", capabilities: [
            .init(capability: "report.handle", scopes: ["COLLEGE:9", "SCHOOL:17"])])
        XCTAssertFalse(reviewer.canReviewCommunity(school: 9))
        XCTAssertTrue(reviewer.canReviewCommunity(school: 17))
        XCTAssertFalse(reviewer.canReviewCommunity(school: nil))
    }

    func testPrivateDestinationsCannotBecomeCampusCards() throws {
        let link = try XCTUnwrap(CampusLink(url: URL(string: "unipo://review/91")!))
        XCTAssertEqual(link, .reviewReceipt(91))
        XCTAssertNil(link.shareKind)
        XCTAssertNil(link.sharePath)
        for raw in ["unipo://review/0","unipo://review/91/appeal","unipo://review/91?restore=1"] {
            XCTAssertNil(CampusLink(url: URL(string: raw)!))
        }
    }
}
