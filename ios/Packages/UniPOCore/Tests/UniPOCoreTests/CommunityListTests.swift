import XCTest
@testable import UniPOCore

final class CommunityListTests: XCTestCase {
    private struct Entry: Identifiable, Decodable {
        let id: Int
    }
    private func page(_ ids: [Int], _ next: String? = nil) -> CommunityPage<Entry> {
        .init(items: ids.map(Entry.init(id:)), nextCursor: next, hasMore: next != nil, limit: 20)
    }

    @MainActor
    func testNewSelectionRejectsLateOldPageAndItsCursor() async {
        let list = CommunityList<Entry>()
        await list.reload { _ in self.page([2], "next") }
        await list.reload(more: true) { cursor in
            XCTAssertEqual(cursor, "next")
            await list.reload(clear: true) { position in
                XCTAssertTrue(list.rows.isEmpty)
                XCTAssertNil(position)
                return self.page([11, 9], "new")
            }
            return self.page([1], "old")
        }
        XCTAssertEqual(list.rows.map(\.id), [11, 9])
        XCTAssertEqual(list.cursor, "new")
        XCTAssertFalse(list.loading)
    }

    @MainActor
    func testPageDeduplicationCursorLoopAndRetry() async {
        let list = CommunityList<Entry>()
        await list.reload { _ in self.page([7, 7, 6], "cursor") }
        await list.reload(more: true) { _ in self.page([1], "cursor") }
        XCTAssertEqual(list.rows.map(\.id), [7, 6])
        XCTAssertNotNil(list.error)
        await list.reload(more: true) { _ in self.page([6, 5, 4]) }
        XCTAssertEqual(list.rows.map(\.id), [7, 6, 5, 4])
        XCTAssertNil(list.error)
        await list.reload(more: true) { _ in XCTFail("No next page"); return self.page([]) }
        list.remove(5)
        XCTAssertEqual(list.rows.map(\.id), [7, 6, 4])
    }

    @MainActor
    func testCancelledLoadDoesNotPublishOrStayBusy() async {
        let list = CommunityList<Entry>()
        await list.reload { _ in self.page([8]) }
        let task = Task { @MainActor in
            await list.reload { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return self.page([200], "obsolete")
            }
        }
        await task.value
        XCTAssertEqual(list.rows.map(\.id), [8])
        XCTAssertFalse(list.loading)
        XCTAssertNil(list.error)
    }
}
