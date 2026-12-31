import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import UniPOCore

final class ReplyViewportTests: XCTestCase {
    func testOpeningStopsAfterFirstLinesAndLeavesParentOnScreen() {
        XCTAssertEqual(ReplyViewport.openingHeight(row: 76, viewport: 600, text: 112), 76)
        XCTAssertEqual(ReplyViewport.openingHeight(row: 5_000, viewport: 600, text: 112), 130)
        XCTAssertEqual(ReplyViewport.openingHeight(row: 5_000, viewport: 200, text: 320), 150)
        for height in stride(from: 120, through: 1_360, by: 5) {
            let limit = CGFloat(height) * 0.75
            for text in [CGFloat(84), 112, 170, 260, 378] {
                let opening = ReplyViewport.openingHeight(row: 4_000, viewport: CGFloat(height), text: text)
                XCTAssertLessThanOrEqual(opening, limit)
                XCTAssertLessThanOrEqual(opening, text + 18)
                XCTAssertGreaterThan(opening, 0)
            }
        }
    }

    func testNoProvisionalLayoutProducesAVisibleTarget() {
        for invalid in [CGFloat.zero, -1, .infinity, .nan] {
            XCTAssertEqual(ReplyViewport.openingHeight(row: invalid, viewport: 360, text: 112), 0)
            XCTAssertEqual(ReplyViewport.openingHeight(row: 150, viewport: invalid, text: 112), 0)
            XCTAssertEqual(ReplyViewport.openingHeight(row: 150, viewport: 360, text: invalid), 0)
        }
    }

    func testOnlyFirstLayoutCanMoveAndMorePagesArePassive() throws {
        var viewport = ReplyViewport()
        viewport.request(root: 41, opening: true)
        let tap = try XCTUnwrap(viewport.pending)
        XCTAssertTrue(tap.opening)
        XCTAssertEqual(tap.root, 41)
        XCTAssertTrue(viewport.consume(tap))
        XCTAssertFalse(viewport.consume(tap))
        XCTAssertNil(viewport.pending)
    }

    func testRapidCloseAndReopenCannotReuseOldChildren() throws {
        var viewport = ReplyViewport()
        viewport.request(root: 22, opening: true)
        let old = try XCTUnwrap(viewport.pending)
        viewport.request(root: 22, opening: false)
        let collapse = try XCTUnwrap(viewport.pending)
        XCTAssertFalse(collapse.opening)
        XCTAssertFalse(viewport.consume(old))
        viewport.request(root: 22, opening: true)
        let current = try XCTUnwrap(viewport.pending)
        XCTAssertFalse(viewport.consume(old))
        XCTAssertFalse(viewport.consume(collapse))
        XCTAssertTrue(viewport.consume(current))
    }

    func testCollapsePreservesTheSelectedRootEvenWhenAnotherBranchArrives() throws {
        var viewport = ReplyViewport()
        viewport.request(root: 11, opening: true)
        let pending = try XCTUnwrap(viewport.pending)
        viewport.request(root: 43, opening: false)
        XCTAssertFalse(viewport.consume(pending))
        let target = try XCTUnwrap(viewport.pending)
        XCTAssertFalse(target.opening)
        XCTAssertEqual(target.root, 43)
        XCTAssertTrue(viewport.consume(target))
    }

    func testDragOrIdentityChangeRevokesPendingRequestAndLateSubmission() throws {
        var viewport = ReplyViewport()
        viewport.request(root: 80, opening: true)
        let pending = try XCTUnwrap(viewport.pending)
        viewport.cancel()
        XCTAssertFalse(viewport.consume(pending))
        let sending = viewport.generation
        viewport.cancel()
        XCTAssertNotEqual(sending, viewport.generation)
        XCTAssertNil(viewport.pending)
    }
}
