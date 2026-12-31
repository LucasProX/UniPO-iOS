import Foundation
import XCTest
@testable import UniPOCore

final class PhotoListEditTests: XCTestCase {
    func testPhotoMovedWhileMenuWasOpenUsesItsCurrentPositionAndBytes() {
        let first = MarketDraft.ImageSlot(uploaded: 101)
        var second = MarketDraft.ImageSlot(jpeg: Data([2]))
        let last = MarketDraft.ImageSlot(uploaded: 103)
        let menuID = second.id
        second.jpeg = Data([7, 8, 9])
        var rows = [last, first, second]
        XCTAssertTrue(PhotoListEdit.earlier.apply(to: &rows, id: menuID))
        XCTAssertEqual(rows, [last, second, first])
        XCTAssertTrue(PhotoListEdit.cover.apply(to: &rows, id: menuID))
        XCTAssertEqual(rows, [second, last, first])
        XCTAssertEqual(rows.first?.jpeg, Data([7, 8, 9]))
        XCTAssertTrue(PhotoListEdit.later.apply(to: &rows, id: menuID))
        XCTAssertEqual(rows, [last, second, first])
        XCTAssertTrue(PhotoListEdit.remove.apply(to: &rows, id: menuID))
        XCTAssertEqual(rows, [last, first])
    }

    func testExpiredMenuCannotRestoreDeletedPhotosOrActOnAnotherSlot() {
        let old = MarketDraft.ImageSlot(uploaded: 103)
        let new = MarketDraft.ImageSlot(uploaded: 103)
        var rows = [new]
        for edit in [PhotoListEdit.cover, .earlier, .later, .remove] {
            XCTAssertFalse(edit.apply(to: &rows, id: old.id))
            XCTAssertEqual(rows, [new])
        }
        XCTAssertFalse(PhotoListEdit.earlier.apply(to: &rows, id: new.id))
        XCTAssertFalse(PhotoListEdit.later.apply(to: &rows, id: new.id))
        XCTAssertFalse(PhotoListEdit.cover.apply(to: &rows, id: new.id))
        XCTAssertEqual(rows, [new])
        rows.append(new)
        XCTAssertFalse(PhotoListEdit.remove.apply(to: &rows, id: new.id))
        XCTAssertEqual(rows, [new, new])
    }
}
