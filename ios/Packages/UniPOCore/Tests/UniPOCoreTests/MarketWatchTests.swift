import Foundation
import XCTest
@testable import UniPOCore

final class MarketWatchTests: XCTestCase {
    private let board = #"{"capacity":12,"items":[{"id":50,"q":"","category":"","condition":"","itemId":415,"maxCents":3000,"unread":0,"through":6},{"id":11,"q":"高数","category":"教材书籍","condition":"","maxCents":3000,"unread":2,"through":120}]}"#

    func testLiteralFiltersZeroAndTargetStayDistinct() throws {
        let free = MarketCriteria(text:"  %_  ",category:"全部",maxCents:0)
        XCTAssertTrue(free.valid)
        XCTAssertEqual(free.text,"%_")
        XCTAssertEqual(free.summary,"免费送")
        XCTAssertEqual(free.fields["maxCents"] as? Int,0)
        XCTAssertFalse(free.sameWatch(as:MarketCriteria(text:"%_")))
        XCTAssertTrue(MarketCriteria(text:"Git").sameWatch(as:.init(text:"git")))
        let item = MarketCriteria(maxCents:2000,itemID:20)
        XCTAssertEqual(Set(item.fields.keys),["maxCents","itemId"])
        XCTAssertTrue(item.sameWatch(as:.init(maxCents:1,itemID:20)))
        XCTAssertFalse(item.sameWatch(as:.init(maxCents:2000,itemID:21)))
        for bad in [MarketCriteria(), .init(maxCents:-1), .init(maxCents:10000001), .init(itemID:20),
                    .init(text:"a\nb"), .init(category:"未知"), .init(text:String(repeating:"人",count:61)),
                    .init(condition:"其他"), .init(text:"课程",maxCents:20,itemID:12)] {
            XCTAssertFalse(bad.valid)
        }
    }

    func testHiddenTitlesAndReadSnapshot() throws {
        let model = try JSONDecoder().decode(MarketWatchBoard.self,from:Data(board.utf8))
        XCTAssertEqual(model.capacity,12)
        XCTAssertEqual(model.changes,1)
        XCTAssertEqual(model.items[0].title,"物品暂不可见")
        XCTAssertNil(model.items[0].badge)
        XCTAssertEqual(model.items[1].criteria.summary,"教材书籍 · ¥30 以内")
        XCTAssertEqual(model.sorted.map(\.id),[11,50])
        XCTAssertEqual(model.sorted.first?.badge,"2 件更新")
        XCTAssertEqual(model.sorted.first?.through,120)
    }

    func testDropUsesLastAskingPriceAndItemIdentity() throws {
        let sample = #"{"sequence":91,"unread":true,"kind":"DROP","previousCents":3600,"item":{"id":55,"title":"书","description":"带笔记","category":"教材书籍","condition":"轻微使用","seller":{"id":8,"uid":"eight","nickname":"同学"},"photos":[],"priceCents":2799,"originalPriceCents":11800,"favorite":false,"mine":false,"favoriteCount":1,"version":2,"status":"LISTED","location":"一教","handover":"当面自提","createdAt":"a","updatedAt":"b"}}"#
        let hit = try JSONDecoder().decode(MarketHit.self,from:Data(sample.utf8))
        XCTAssertEqual(hit.id,55)
        XCTAssertEqual(hit.reason,"降了 ¥8.01")
        let raised = try JSONDecoder().decode(MarketHit.self,from:Data(sample.replacingOccurrences(of:"2799",with:"4000").utf8))
        XCTAssertNil(raised.reason)
    }

    @MainActor
    func testSessionChangeClearsBuyerTermsAndInvalidatesLateResponse() async throws {
        let store = MarketWatchStore()
        let old = try JSONDecoder().decode(MarketWatchBoard.self,from:Data(board.utf8))
        let empty = MarketWatchBoard(items:[],capacity:12)
        await store.reload(revision:7){old}
        XCTAssertNil(store.board(for:8))
        await store.reload(revision:7){
            await store.reload(revision:8){empty}
            return old
        }
        XCTAssertNil(store.board(for:7))
        XCTAssertEqual(store.board(for:8)?.items.count,0)
        await store.reload(revision:8){
            store.clear()
            return old
        }
        XCTAssertNil(store.board(for:8))
        XCTAssertFalse(store.loading)
        await store.reload(revision:8){old}
        await store.reload(revision:8){ throw URLError(.userAuthenticationRequired) }
        XCTAssertNil(store.board(for:8))
        XCTAssertNotNil(store.issue)
    }
}
