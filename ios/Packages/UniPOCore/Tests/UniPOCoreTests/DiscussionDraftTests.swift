import XCTest
import Foundation
@testable import UniPOCore

final class DiscussionDraftTests: XCTestCase {
    func testPreparedPayloadIsStableAcrossRetriesAndIsolatedByServerUserSchoolCircleAndParent() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("unipo-draft-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = DiscussionStorage(root: base)
        func scope(_ owner: Int64 = 3, _ school: Int64 = 20, _ circle: Int64 = 18, _ parent: Int64? = nil,
                   _ server: String = "a") -> DiscussionDraft.Scope {
            DiscussionDraft.Scope(server: URL(string: "https://\(server).invalid/api/v1")!, owner: owner, school: school,
                                  circle: circle, parent: parent)
        }
        var note = DiscussionDraft()
        note.body = "周二拍照"
        note.pictures = [.init(bytes: Data([0x11, 0x22, 0x33]))]
        XCTAssertThrowsError(try note.prepare())
        note.pictures[0].uploaded = 91
        note.file = 11
        try note.prepare()
        try await store.save(note, scope: scope())
        for key in [scope(4), scope(3, 21), scope(3, 20, 22), scope(3, 20, 18, 55), scope(3, 20, 18, nil, "b")] {
            let value = try await store.read(key)
            XCTAssertNil(value)
        }
        let recovered = try await store.read(scope())
        var copy = try XCTUnwrap(recovered)
        try copy.prepare()
        XCTAssertEqual(copy, note)
        copy.file = 12
        try copy.prepare()
        XCTAssertNotEqual(copy.intent, note.intent)
        try await store.save(DiscussionDraft(), scope: scope())
        let gone = try await store.read(scope())
        XCTAssertNil(gone)
    }

    func testBadPhotosAndOversizeDraftsAreRejected() {
        var draft = DiscussionDraft()
        draft.pictures = [.init(bytes: Data())]
        XCTAssertFalse(draft.wellFormed)
        draft.pictures = []
        draft.body = String(repeating: "语", count: 2401)
        XCTAssertFalse(draft.wellFormed)
        draft.body = ""
        draft.pictures = [.init(bytes: Data([1])), .init(bytes: Data([2]))]
        draft.pictures[0].uploaded = 2
        draft.pictures[1].uploaded = 2
        XCTAssertThrowsError(try draft.prepare())
    }

    func testLateAutosaveAndStaleListCannotRestoreOrDeleteAnotherReply() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = DiscussionStorage(root:root)
        let host = URL(string:"https://example.invalid/api")!
        let key = DiscussionDraft.Scope(server:host,owner:2,school:3,circle:4,parent:5)
        let (_,first) = try await store.begin(key)
        var note = DiscussionDraft()
        note.body = "约在西门"
        try await store.write(note,editor:first,sequence:2)
        let summaries = try await store.pending(server:host,owner:2,school:3)
        let old = try XCTUnwrap(summaries.first)
        do { try await store.write(DiscussionDraft(),editor:first,sequence:1); XCTFail("晚到的自动保存不应成功") }
        catch is CancellationError {}
        let (original,second) = try await store.begin(key)
        XCTAssertEqual(original,note)
        var newer = note
        newer.body = "改在东门"
        try await store.write(newer,editor:second,sequence:1)
        do { try await store.write(note,editor:first,sequence:3); XCTFail("旧页面不应覆盖新回复") }
        catch is ToolIssue {}
        do { try await store.erase(key,revision:old.revision); XCTFail("旧列表不应删除新回复") }
        catch is ToolIssue {}
        try await store.eraseSent(note,editor:first)
        let saved = try await store.read(key)
        XCTAssertEqual(saved,newer)
        try await store.eraseSent(newer,editor:second)
        do { try await store.write(newer,editor:second,sequence:2); XCTFail("发送成功后不应重新建稿") }
        catch is ToolIssue {}
        let cleared = try await store.read(key)
        XCTAssertNil(cleared)
    }

    func testLogoutInvalidatesOpenWriterEvenBeforeItsFirstAutosave() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = DiscussionStorage(root:root)
        let host = URL(string:"https://example.invalid/api")!
        let key = DiscussionDraft.Scope(server:host,owner:2,school:3,circle:4)
        let (_,old) = try await store.begin(key)
        try await store.eraseAccount(server:host,owner:2)
        var note = DiscussionDraft()
        note.body = "旧账号刚刚退出"
        do { try await store.write(note,editor:old,sequence:1); XCTFail("退出后不应补存") }
        catch is ToolIssue {}
        let (_,new) = try await store.begin(key)
        try await store.write(note,editor:new,sequence:1)
        let summaries = try await store.pending(server:host,owner:2,school:3)
        try await store.erase(key,revision:XCTUnwrap(summaries.first).revision)
        let removed = try await store.read(key)
        XCTAssertNil(removed)
    }
}
