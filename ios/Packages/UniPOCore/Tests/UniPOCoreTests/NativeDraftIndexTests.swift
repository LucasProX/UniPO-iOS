import Foundation
import XCTest
@testable import UniPOCore

final class NativeDraftIndexTests: XCTestCase {
    func testTheDraftListOnlyExposesRowsForTheCurrentSchoolOwnerAndService() throws {
        let suite = "draft-list-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let local = ComposeDraftStore(defaults:defaults, environment:"one")
        let remote = ComposeDraftStore(defaults:defaults, environment:"two")
        let post = ComposeDraft(board:"school", title:"作品", content:"草稿", tags:[], images:["image"], link:nil)
        local.save(post,owner:56,scope:"1.A")
        local.save(post,owner:56,scope:"11.B")
        local.save(post,owner:57,scope:"1.C")
        remote.save(post,owner:56,scope:"1.D")
        let result = local.entries(owner:56,school:1)
        XCTAssertEqual(result.map(\.id),["1.A"])
        XCTAssertEqual(result.first?.images,1)
        XCTAssertEqual(local.entries(owner:57,school:1).map(\.id),["1.C"])
        XCTAssertEqual(remote.entries(owner:56,school:1).map(\.id),["1.D"])
        local.clear(scope:"1.A")
        XCTAssertTrue(local.entries(owner:56,school:1).isEmpty)
        XCTAssertEqual(local.entries(owner:56,school:11).count,1)
    }

    func testReplyAndTopicSummariesDoNotMixPrivatePictures() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let files = DiscussionStorage(root:root)
        let base = try XCTUnwrap(URL(string:"https://unipo.example/api"))
        let topic = DiscussionDraft.Scope(server:base, owner:11,school:3,circle:2)
        let reply = DiscussionDraft.Scope(server:base, owner:11,school:3,circle:2,parent:55)
        let foreign = DiscussionDraft.Scope(server:base, owner:12,school:3,circle:2,parent:66)
        var draft = DiscussionDraft()
        draft.title = "公开课"
        draft.pictures = [.init(bytes:Data([1,2,3]))]
        try await files.save(draft,scope:topic)
        draft = DiscussionDraft()
        draft.body = "带上笔记"
        try await files.save(draft,scope:reply)
        try await files.save(draft,scope:foreign)
        let visible = try await files.pending(server:base,owner:11,school:3)
        XCTAssertEqual(visible.map(\.id),[topic,reply])
        XCTAssertEqual(visible.map(\.images),[1,0])
        let other = try await files.pending(server:base,owner:11,school:4)
        XCTAssertTrue(other.isEmpty)
        try await files.erase(reply)
        let result = try await files.pending(server:base,owner:11,school:3)
        XCTAssertEqual(result.map(\.id),[topic])
    }
}
