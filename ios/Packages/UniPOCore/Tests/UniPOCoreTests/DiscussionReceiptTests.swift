import Foundation
import XCTest
@testable import UniPOCore

final class DiscussionReceiptTests: XCTestCase {
    private func scope(_ parent: Int64? = nil) -> DiscussionDraft.Scope {
        .init(server:URL(string:"https://example.invalid/api/v1")!,owner:10,school:12,circle:45,parent:parent)
    }
    private func person(_ id: Int) -> [String:Any] {
        ["id":id,"nickname":"小林","uid":"student-\(id)"]
    }

    func testDraftFileMustMatchBothResourceAndCircle() throws {
        func file(_ circle: Int) throws -> ChannelFile {
            let payload: [String:Any] = ["id":28,"circleId":circle,"author":person(22),"title":"考前笔记",
                "fileName":"笔记.pdf","contentType":"application/pdf","sizeBytes":12288,"canDelete":false,
                "createdAt":"2026-12-20T14:00:00+08:00"]
            return try JSONDecoder().decode(ChannelFile.self,from:JSONSerialization.data(withJSONObject:payload))
        }
        let current = scope()
        XCTAssertTrue(current.matches(file:nil,requested:nil))
        XCTAssertTrue(try current.matches(file:file(45),requested:28))
        XCTAssertFalse(current.matches(file:nil,requested:28))
        XCTAssertFalse(try current.matches(file:file(45),requested:nil))
        XCTAssertFalse(try current.matches(file:file(44),requested:28))
        XCTAssertFalse(try current.matches(file:file(45),requested:27))
    }

    func testOnlyMatchingAcknowledgementCanClearTheDraft() throws {
        func topic(_ owner: Int = 10, circle: Int = 45, parent: Int? = nil) throws -> ChannelTopic {
            var payload: [String:Any] = ["id":28,"circleId":circle,"author":person(owner),"title":"期末互助",
                "content":"周五见","pinned":false,"replies":0,"canDelete":true,
                "createdAt":"2026-12-20T14:00:00+08:00"]
            if let parent { payload["parentId"] = parent }
            return try JSONDecoder().decode(ChannelTopic.self,from:JSONSerialization.data(withJSONObject:payload))
        }
        XCTAssertTrue(try scope().acknowledges(topic()))
        XCTAssertTrue(try scope(18).acknowledges(topic(parent:18)))
        XCTAssertFalse(try scope().acknowledges(topic(11)))
        XCTAssertFalse(try scope().acknowledges(topic(circle:43)))
        XCTAssertFalse(try scope().acknowledges(topic(parent:18)))
        XCTAssertFalse(try scope(18).acknowledges(topic()))
        XCTAssertFalse(try scope(18).acknowledges(topic(parent:17)))
    }

    func testOldReplyCannotEraseNewerChangesUnderTheSameIntent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("unipo-receipt-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let storage = DiscussionStorage(root:root)
        let key = scope()
        var sent = DiscussionDraft()
        sent.title = "约自习"
        sent.body = "明天九点"
        try sent.prepare()
        var newer = sent
        newer.body = "明天十点"
        XCTAssertEqual(sent.intent,newer.intent)
        try await storage.save(newer,scope:key)
        try await storage.eraseSent(sent,scope:key)
        let preserved = try await storage.read(key)
        XCTAssertEqual(preserved,newer)
        try await storage.save(sent,scope:key)
        try await storage.eraseSent(sent,scope:key)
        let cleared = try await storage.read(key)
        XCTAssertNil(cleared)
    }
}
