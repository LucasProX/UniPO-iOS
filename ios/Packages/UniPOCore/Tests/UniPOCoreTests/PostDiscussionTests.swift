import Foundation
import XCTest
@testable import UniPOCore

@MainActor final class PostDiscussionTests: XCTestCase {
    private func row(_ id: Int64, post: Int64 = 7, root: Int64? = nil, parent: Int64? = nil,
                     count: Int = 0, name: String? = nil, missing: Bool = false) -> PostCommentRow {
        let author = AuthorView(id:id,uid:"u\(id)",nickname:"甲\(id)",avatarUrl:nil,role:"USER",
                                level:1,levelTitle:nil,school:nil,college:nil,major:nil,grade:nil,online:nil)
        let comment = CommentView(id:id,postId:post,parentId:parent ?? root,content:"评论\(id)",
                                  likeCount:0,replyCount:0,liked:false,createdAt:nil,author:author)
        return PostCommentRow(id:id,rootId:root ?? id,comment:comment,childCount:count,
                              replyToName:name,missingParent:missing)
    }
    private func page(_ rows:[PostCommentRow],_ cursor:String? = nil,total:Int = 44,anchor:Int64? = nil) -> PostCommentPage {
        .init(items:rows,nextCursor:cursor,hasMore:cursor != nil,limit:20,total:total,anchorRootId:anchor)
    }

    func testReadsFortyOneRepliesInThreeBatchesAndKeepsIndependentRootCursor() async throws {
        var calls = [PostCommentQuery]()
        let store = PostDiscussion { [self] query in
            calls.append(query)
            guard let root = query.root else {
                return query.cursor == nil ? page([row(1),row(2,count:41)],"roots") : page([row(3)])
            }
            let first:Int64 = query.cursor == "b" ? 44 : query.cursor == "a" ? 24 : 4
            let replies = (first...min(44,first+19)).map { row($0,root:root) }
            return page(replies,first == 44 ? nil : first == 24 ? "b":"a")
        }
        await store.refresh(post:7)
        XCTAssertEqual(store.total,44)
        XCTAssertEqual(store.roots.map(\.id),[1,2])
        XCTAssertEqual(calls.count,1)
        XCTAssertEqual(calls.first?.parameters,[URLQueryItem(name:"limit",value:"20")])
        await store.open(2)
        XCTAssertEqual(store.rows(2).count,20)
        store.close(2)
        await store.more(2)
        XCTAssertFalse(store.expanded.contains(2))
        XCTAssertEqual(calls.count,2)
        await store.open(2)
        await store.more(2)
        await store.more()
        await store.more(2)
        XCTAssertEqual(calls.map(\.cursor),[nil,nil,"a","roots","b"])
        XCTAssertEqual(store.rows(2).count,41)
        XCTAssertFalse(store.hasMore(2))
        XCTAssertEqual(store.roots.map(\.id),[1,2,3])
    }

    func testAnchorShowsVisibleNestedReplyAndNeverGuessesMissingParents() async throws {
        let store = PostDiscussion { [self] query in
            XCTAssertEqual(query.anchor,81)
            if query.root == nil {
                return page([row(4),row(8,count:99),row(12,parent:11,missing:true)],anchor:8)
            }
            XCTAssertEqual(query.root,8)
            return page([row(81,root:8,parent:80,name:"可见名字")],"next",anchor:8)
        }
        await store.refresh(post:7,anchor:81)
        XCTAssertEqual(store.roots.map(\.id),[4,8,12])
        XCTAssertEqual(store.find(81)?.replyToName,"可见名字")
        XCTAssertTrue(store.expanded.contains(8))
        XCTAssertTrue(store.find(12)?.missingParent == true)
        XCTAssertNil(store.find(80))
        XCTAssertNil(store.find(11))
        store.received(row(100,root:8,parent:81).comment,reveal:true)
        XCTAssertEqual(store.find(100)?.rootId,8)
        XCTAssertEqual(store.find(100)?.replyToName,"甲81")
        XCTAssertEqual(store.find(8)?.childCount,100)
    }

    func testCancelledOpeningAndLatePageCannotRestoreDeletedOrForeignComments() async {
        var waiting:CheckedContinuation<PostCommentPage,Never>?
        let store = PostDiscussion { [self] query in
            if query.root == nil { return page([row(2,count:20)]) }
            return await withCheckedContinuation { waiting = $0 }
        }
        await store.refresh(post:7)
        let first = Task { await store.open(2) }
        while waiting == nil { await Task.yield() }
        store.close(2)
        waiting?.resume(returning:page([row(8,root:2)]))
        waiting = nil
        await first.value
        XCTAssertTrue(store.rows(2).isEmpty)
        let second = Task { await store.open(2) }
        while waiting == nil { await Task.yield() }
        store.clear()
        waiting?.resume(returning:page([row(8,root:2)]))
        await second.value
        XCTAssertNil(store.find(8))
        XCTAssertTrue(store.roots.isEmpty)
        XCTAssertEqual(store.total,0)
        XCTAssertTrue(store.expanded.isEmpty)
    }

    func testRetryKeepsVisibleRowsAndRejectsWrongPostsAndRepeatedCursors() async {
        var attempts = 0
        let store = PostDiscussion { [self] query in
            if query.root == nil { return page([row(5,count:4)]) }
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            if attempts == 2 { return page([row(6,root:5)],"a") }
            if attempts == 3 { return page([row(7,post:8,root:5)]) }
            if attempts == 4 { return page([row(7,root:5)],"a") }
            return page([row(6,root:5),row(7,root:5),row(8,root:5),row(9,root:5)])
        }
        await store.refresh(post:7)
        await store.open(5)
        XCTAssertNotNil(store.problem(5))
        await store.more(5)
        XCTAssertNil(store.problem(5))
        store.received(row(9,root:5).comment,reveal:false)
        await store.more(5)
        XCTAssertEqual(store.rows(5).map(\.id),[6,9])
        XCTAssertNotNil(store.problem(5))
        await store.more(5)
        XCTAssertNotNil(store.problem(5))
        await store.more(5)
        XCTAssertNil(store.problem(5))
        XCTAssertEqual(store.rows(5).map(\.id),[6,9,7,8])
        XCTAssertFalse(store.hasMore(5))
    }

    func testPageStartedBeforeNewReplyCannotUndoConfirmedCount() async {
        var waiting:CheckedContinuation<PostCommentPage,Never>?
        let store = PostDiscussion { [self] query in
            if query.root == nil { return page([row(1,count:1)],total:2) }
            return await withCheckedContinuation { waiting = $0 }
        }
        await store.refresh(post:7)
        let read = Task { await store.open(1) }
        while waiting == nil { await Task.yield() }
        store.received(row(3,root:1).comment,reveal:true)
        waiting?.resume(returning:page([row(2,root:1)],total:2))
        await read.value
        XCTAssertEqual(store.total,3)
        XCTAssertEqual(store.find(1)?.childCount,2)
        XCTAssertEqual(Set(store.rows(1).map(\.id)),[2,3])
    }
}
