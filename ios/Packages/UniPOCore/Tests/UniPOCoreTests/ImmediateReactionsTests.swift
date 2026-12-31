import Foundation
import XCTest
@testable import UniPOCore

@MainActor final class ImmediateReactionsTests: XCTestCase {
    private let writer = ImmediateReactions()
    private let revision: UInt64 = 41
    private func example() throws -> PostView {
        let raw = #"{"id":3,"board":"school","title":"早课","content":"带学生证","likeCount":9,"favoriteCount":2,"author":{"id":1,"uid":"u","nickname":"小雨","role":"USER","level":1}}"#
        return try JSONDecoder().decode(PostView.self,from:Data(raw.utf8))
    }
    func testCoalesceAndRollback() async throws {
        let post = try example()
        XCTAssertTrue(writer.choose(.heart,for:post,revision:revision))
        XCTAssertEqual(writer.resolve(.heart,for:post,revision:revision),.init(true,10))
        XCTAssertFalse(writer.choose(.heart,for:post,revision:revision))
        try await writer.flush(.heart,id:post.id,revision:revision,current:{true},
                               write:{ _ in XCTFail("cancelled pair") },committed:{ _ in XCTFail() })
        XCTAssertTrue(writer.choose(.save,for:post,revision:revision))
        do {
            try await writer.flush(.save,id:post.id,revision:revision,current:{true},
                                   write:{ _ in throw URLError(.notConnectedToInternet) },committed:{ _ in XCTFail() })
            XCTFail("offline request")
        } catch {}
        XCTAssertEqual(writer.resolve(.save,for:post,revision:revision),.init(false,2))
    }

    func testSeparateWritersForSeparateMetricsAndLastTapWins() async throws {
        var post = try example()
        XCTAssertTrue(writer.choose(.heart,for:post,revision:revision))
        XCTAssertTrue(writer.choose(.save,for:post,revision:revision))
        var calls:[Bool] = []
        try await writer.flush(.heart,id:post.id,revision:revision,current:{true},write:{ on in
            calls.append(on)
            if on { XCTAssertFalse(writer.choose(.heart,for:post,revision:revision)) }
        },committed:{ value in post = post.applying(value,to:.heart) })
        XCTAssertEqual(calls,[true,false])
        XCTAssertEqual(post.metric(.heart),.init(false,9))
        XCTAssertEqual(writer.resolve(.save,for:post,revision:revision),.init(true,3))
        post.commentCount = 44
        try await writer.flush(.save,id:post.id,revision:revision,current:{true},write:{_ in},
                               committed:{value in post = post.applying(value,to:.save)})
        XCTAssertEqual(post.commentTotal,44)
        XCTAssertEqual(post.metric(.save),.init(true,3))
    }

    func testRevisionIsolatesPendingPreferences() async throws {
        let post = try example()
        XCTAssertTrue(writer.choose(.heart,for:post,revision:revision,force:true))
        XCTAssertFalse(writer.choose(.heart,for:post,revision:revision,force:true))
        XCTAssertEqual(writer.resolve(.heart,for:post,revision:revision+1),.init(false,9))
        var valid = true
        try await writer.flush(.heart,id:post.id,revision:revision,current:{valid},write:{ _ in valid = false },
                               committed:{ _ in XCTFail("changed identity") })
        XCTAssertEqual(writer.resolve(.heart,for:post,revision:revision),.init(false,9))
    }
}
