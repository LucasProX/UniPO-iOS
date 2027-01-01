import Foundation
import XCTest
@testable import UniPOCore

final class PostReplyTests: XCTestCase {
    @MainActor func testRecoveryAfterSendingWhileHiddenChecksPostRecipientAndAuthorBeforeRemovingDraft() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let notes = PrivateNotebook(folder:dir)
        let viewer = PrivateNotebook.Space(owner:8,school:2)
        let editor = PostReplyEditor(notes:notes)
        editor.bind(post:19,viewer:nil)
        editor.text("这周三有空")
        XCTAssertTrue(editor.unsavedInput)
        editor.bind(post:19,viewer:viewer)
        XCTAssertFalse(editor.unsavedInput)
        editor.reply(to:7)
        let intent = editor.intent
        XCTAssertTrue(editor.confirmRedirect(to:10))
        XCTAssertTrue(editor.confirmRedirect(to:nil))
        XCTAssertFalse(editor.confirmRedirect(to:7))
        let user = AuthorView(id:8,uid:"8",nickname:"同学",avatarUrl:nil,role:"USER",level:1,levelTitle:nil,
                              school:nil,college:nil,major:nil,grade:nil,online:nil)
        func receipt(_ post:Int64,_ parent:Int64?) -> CommentView {
            CommentView(id:76,postId:post,parentId:parent,content:"这周三有空",likeCount:0,
                        replyCount:0,liked:false,createdAt:nil,author:user)
        }
        XCTAssertFalse(editor.acknowledge(receipt(18,7),intent:intent,parent:7,author:8,viewer:viewer))
        XCTAssertFalse(editor.acknowledge(receipt(19,9),intent:intent,parent:7,author:8,viewer:viewer))
        XCTAssertFalse(editor.acknowledge(receipt(19,7),intent:intent,parent:7,author:9,viewer:viewer))
        XCTAssertFalse(editor.acknowledge(receipt(19,7),intent:intent,parent:7,author:8,viewer:.init(owner:8,school:3)))
        XCTAssertEqual(try ReplyDraft.entries(viewer,notes:notes).first?.value.intent,intent)
        editor.text("这周四有空")
        XCTAssertTrue(editor.acknowledge(receipt(19,7),intent:intent,parent:7,author:8,viewer:viewer))
        XCTAssertEqual(editor.content,"这周四有空")
        XCTAssertTrue(editor.acknowledge(receipt(19,7),intent:editor.intent,parent:7,author:8,viewer:viewer))
        XCTAssertFalse(editor.confirmRedirect(to:8))
        XCTAssertTrue(try ReplyDraft.entries(viewer,notes:notes).isEmpty)
    }
    @MainActor func testRecoveryNewIntentAndIdentityBoundary() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PrivateNotebook(folder: dir)
        let one = PrivateNotebook.Space(owner: 7, school: 2)
        let editor = PostReplyEditor(notes: store)
        editor.bind(post: 5, viewer: nil)
        editor.text("写在登录之前")
        editor.bind(post: 5, viewer: one)
        XCTAssertEqual(editor.content, "写在登录之前")
        editor.reply(to: 17)
        let intent = editor.intent
        editor.bind(post: 5, viewer: nil, recovering: true)
        editor.bind(post: 5, viewer: one)
        XCTAssertEqual(editor.intent, intent)
        let other = PostReplyEditor(notes: store)
        other.bind(post: 5, viewer: one)
        XCTAssertEqual(other.intent, intent)
        XCTAssertEqual(other.parent, 17)
        other.text("已改动")
        XCTAssertNotEqual(other.intent, intent)
        editor.sent(intent)
        XCTAssertNotNil(editor.issue)
        XCTAssertEqual(try ReplyDraft.entries(one, notes: store).first?.value.text, "已改动")
        editor.bind(post: 5, viewer: .init(owner: 7, school: 3))
        XCTAssertEqual(editor.content, "")
        editor.bind(post: 5, viewer: .init(owner: 8, school: 2))
        XCTAssertNil(editor.parent)
        other.sent(intent)
        XCTAssertEqual(other.content, "已改动")
        other.sent(other.intent)
        XCTAssertTrue(try ReplyDraft.entries(one, notes: store).isEmpty)
    }

    @MainActor func testExitOffersSavedDraftAndRemovesOnlyExplicitlyDiscardedIntent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = PrivateNotebook(folder: dir)
        let owner = PrivateNotebook.Space(owner: 7, school: 2)
        let editor = PostReplyEditor(notes: notes)
        editor.bind(post: 19, viewer: owner)
        editor.text("  \n ")
        XCTAssertNil(editor.exitDraft)
        editor.text("第三排靠窗")
        editor.reply(to: 3)
        let request = try XCTUnwrap(editor.exitDraft)
        XCTAssertTrue(request.isSaved)
        XCTAssertFalse(editor.unsavedInput)
        XCTAssertTrue(editor.resolveExit(request, keeping: true))
        let reopened = PostReplyEditor(notes: notes)
        reopened.bind(post: 19, viewer: owner)
        XCTAssertEqual(reopened.content, "第三排靠窗")
        XCTAssertEqual(reopened.parent, 3)
        let stale = try XCTUnwrap(reopened.exitDraft)
        reopened.text("第五排靠窗")
        XCTAssertFalse(reopened.resolveExit(stale, keeping: false))
        XCTAssertEqual(reopened.content, "第五排靠窗")
        let current = try XCTUnwrap(reopened.exitDraft)
        XCTAssertTrue(reopened.resolveExit(current, keeping: false))
        XCTAssertTrue(reopened.content.isEmpty)
        XCTAssertNil(reopened.parent)
        XCTAssertNil(reopened.exitDraft)
        XCTAssertFalse(reopened.resolveExit(current, keeping: false))
        XCTAssertTrue(try ReplyDraft.entries(owner, notes: notes).isEmpty)
    }

    @MainActor func testExitCannotKeepOrDiscardReplacedDraftOrCrossIdentity() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = PrivateNotebook(folder: dir)
        let owner = PrivateNotebook.Space(owner: 7, school: 2)
        let editor = PostReplyEditor(notes: notes)
        editor.bind(post: 2, viewer: owner)
        editor.text("旧草稿")
        let pending = try XCTUnwrap(editor.exitDraft)
        let other = PostReplyEditor(notes: notes)
        other.bind(post: 2, viewer: owner)
        let otherExit = try XCTUnwrap(other.exitDraft)
        let fresh = PostReplyEditor(notes: notes)
        fresh.bind(post: 2, viewer: owner)
        fresh.text("另一页写的新内容")
        XCTAssertFalse(editor.resolveExit(pending, keeping: false))
        XCTAssertFalse(other.resolveExit(otherExit, keeping: true))
        XCTAssertEqual(editor.content, "旧草稿")
        XCTAssertNotNil(editor.issue)
        XCTAssertEqual(other.content, "旧草稿")
        let local = try XCTUnwrap(editor.exitDraft)
        XCTAssertFalse(local.isSaved)
        XCTAssertTrue(editor.resolveExit(local, keeping: false))
        XCTAssertEqual(try ReplyDraft.entries(owner, notes: notes).first?.value.text, "另一页写的新内容")
        let target = try XCTUnwrap(fresh.exitDraft)
        fresh.bind(post: 2, viewer: owner, recovering: true)
        XCTAssertFalse(fresh.resolveExit(target, keeping: false))
        fresh.bind(post: 2, viewer: .init(owner: 7, school: 9))
        fresh.text("换学校以后")
        XCTAssertFalse(fresh.resolveExit(target, keeping: false))
        XCTAssertEqual(fresh.content, "换学校以后")
        XCTAssertEqual(try ReplyDraft.entries(owner, notes: notes).first?.value.text, "另一页写的新内容")
    }

    @MainActor func testGuestExitAndLoginCollisionNeverRemoveTheExistingComment() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = PrivateNotebook(folder: dir)
        let owner = PrivateNotebook.Space(owner: 7, school: 2)
        let saved = PostReplyEditor(notes: notes)
        saved.bind(post: 2, viewer: owner)
        saved.text("原有草稿")
        let editor = PostReplyEditor(notes: notes)
        editor.bind(post: 2, viewer: nil)
        editor.text("游客输入")
        let guest = try XCTUnwrap(editor.exitDraft)
        XCTAssertFalse(guest.isSaved)
        XCTAssertFalse(editor.resolveExit(guest, keeping: true))
        editor.bind(post: 2, viewer: owner)
        XCTAssertFalse(editor.resolveExit(guest, keeping: false))
        XCTAssertEqual(editor.content, "游客输入")
        let conflict = try XCTUnwrap(editor.exitDraft)
        XCTAssertFalse(conflict.isSaved)
        XCTAssertTrue(editor.resolveExit(conflict, keeping: false))
        XCTAssertTrue(editor.content.isEmpty)
        XCTAssertEqual(try ReplyDraft.entries(owner, notes: notes).first?.value.text, "原有草稿")
    }

    func testDeepThreadsOrphansAndDuplicates() throws {
        func make(_ id: Int64, _ parent: Int64?) -> CommentView {
            let owner = AuthorView(id: 2, uid: "00000002", nickname: "猫", avatarUrl:nil,role:"USER",level:1,
                                   levelTitle:nil,school:nil,college:nil,major:nil,grade:nil,online:nil)
            return CommentView(id: id, postId: 2, parentId:parent,content:"评论",likeCount:0,
                               replyCount:0,liked:false,createdAt:nil,author:owner)
        }
        let deep = (1...500).map { i in make(Int64(i), i == 1 ? nil : Int64(i-1)) }
        let rows = deep.reversed() + [make(501,nil),make(505,504),make(508,509),make(509,508),make(5,nil)]
        let result = CommentThreads.group(Array(rows),accepted:501)
        XCTAssertEqual(result.first?.root.id,501)
        XCTAssertEqual(result.first(where: { $0.root.id == 1 })?.replies.count,499)
        XCTAssertEqual(result.reduce(0) { $0 + $1.replies.count + 1 },504)
    }
}
