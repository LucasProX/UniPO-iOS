import Foundation
import XCTest
@testable import UniPOCore

final class AuthorPrivacyTests: XCTestCase {
    private let visible = #"{"id":39,"uid":"QY104","nickname":"海风","avatarUrl":"avatar39","role":"USER","level":3,"levelTitle":"启程","school":"青岚","college":"设计","major":"摄影","grade":"大二","online":true}"#
    private let hidden = #"{"id":null,"uid":"00000000","nickname":"Anonymous","role":"USER","level":1,"levelTitle":"Newcomer","online":false}"#

    func testMixedFeedDoesNotDropThePageForANullAnonymousAuthor() throws {
        let rows = """
        [{"id":1,"board":"CAMPUS","title":"甲","content":"一","author":\(hidden)},
         {"id":2,"board":"CAMPUS","title":"乙","content":"二","author":\(visible)}]
        """
        let posts = try JSONDecoder().decode([PostView].self, from: Data(rows.utf8))
        XCTAssertEqual(posts.count, 2)
        let item = try XCTUnwrap(posts.first?.author)
        XCTAssertEqual(item.nickname, "匿名同学")
        XCTAssertFalse(StudentPlate.visibleUID(item.uid))
        XCTAssertNil(item.levelTitle)
        XCTAssertEqual(posts.last?.author.id, 39)
        XCTAssertEqual(posts.last?.author.nickname, "海风")
        XCTAssertEqual(posts.last?.author.online, true)
    }

    func testAnonymousPeerNeverReplaysDetailsFromOlderResponses() throws {
        let old = visible.replacingOccurrences(of: "QY104", with: "00000000")
                         .replacingOccurrences(of: "USER", with: "ADMIN")
        let conversation = Data("{\"id\":91,\"peer\":\(old)}".utf8)
        let row = try JSONDecoder().decode(ConversationView.self, from: conversation)
        let peer = row.peer
        XCTAssertEqual(peer, try JSONDecoder().decode(AuthorView.self, from: Data(hidden.utf8)))
        XCTAssertEqual(peer.id, 0)
        XCTAssertNil(peer.avatarUrl)
        XCTAssertEqual(peer.role, "USER")
        XCTAssertEqual(peer.level, 0)
        XCTAssertNil(peer.school)
        XCTAssertNil(peer.college)
        XCTAssertNil(peer.major)
        XCTAssertNil(peer.grade)
        XCTAssertNil(peer.online)
        let saved = String(decoding: try JSONEncoder().encode(peer), as: UTF8.self)
        XCTAssertFalse(saved.contains("海风"))
        XCTAssertFalse(saved.contains("avatar39"))
    }

    func testMissingAnActualUserIDDoesNotSilentlyBecomeAnonymous() throws {
        let missing = hidden.replacingOccurrences(of: "00000000", with: "QY104")
        XCTAssertThrowsError(try JSONDecoder().decode(AuthorView.self, from: Data(missing.utf8)))
        let peer = try JSONDecoder().decode(AuthorView.self, from: Data(visible.utf8))
        let data = try JSONEncoder().encode(peer)
        XCTAssertEqual(try JSONDecoder().decode(AuthorView.self, from: data), peer)
        XCTAssertEqual(peer.avatarUrl, "avatar39")
        XCTAssertEqual(peer.level, 3)
        XCTAssertEqual(peer.major, "摄影")
    }
}
