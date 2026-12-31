import Foundation
import XCTest
@testable import UniPOCore

final class CommunityMarksTests: XCTestCase {
    @MainActor func testOverlappingIDsAndFastUndo() async throws {
        let store = CommunityMarks()
        let item = CommunityMark.listing(7)
        let topic = CommunityMark.topicSave(18, 7)
        let file = CommunityMark.fileSave(18, 7)
        let initial = PostSignalValue(false, 8)
        XCTAssertTrue(store.choose(item, value:initial, revision:1))
        XCTAssertTrue(store.choose(topic, value:initial, revision:1))
        XCTAssertFalse(store.visible(file, value:initial, revision:1).on)
        XCTAssertFalse(store.visible(topic, value:initial, revision:2).on)
        var sent: [Bool] = []
        var done: [PostSignalValue] = []
        try await store.flush(item, revision:1, current:{ true }, write:{ on in
            sent.append(on)
            if on { XCTAssertFalse(store.choose(item, value:initial, revision:1)) }
            return .init(on, on ? 14 : 13)
        }, settled:{ done.append($0) })
        XCTAssertEqual(sent,[true,false])
        XCTAssertEqual(done,[.init(false,13)])
        XCTAssertTrue(store.visible(topic,value:initial,revision:1).on)
    }
    @MainActor func testFailedUndoRestoresServerConfirmationAndLaterReadCanReplace() async {
        let store = CommunityMarks()
        let key = CommunityMark.topicHeart(12,42)
        let old = store.startRead()
        let initial = PostSignalValue(false,3)
        XCTAssertTrue(store.choose(key,value:initial,revision:4))
        do {
            try await store.flush(key,revision:4,current:{ true },write:{ on in
                if !on { throw URLError(.timedOut) }
                XCTAssertFalse(store.choose(key,value:initial,revision:4))
                return .init(true,9)
            },settled:{ XCTAssertEqual($0,.init(true,9)) })
            XCTFail("The second request should fail")
        } catch {}
        store.accept(key,value:initial,revision:4,read:old)
        XCTAssertEqual(store.visible(key,value:initial,revision:4),.init(true,9))
        store.accept(key,value:.init(false,17),revision:4,read:store.startRead())
        XCTAssertEqual(store.visible(key,value:initial,revision:4),.init(false,17))
    }
    @MainActor func testAccountChangeAndCoalescing() async throws {
        let store = CommunityMarks()
        let item = CommunityMark.listing(3)
        let value = PostSignalValue(true,5)
        XCTAssertTrue(store.choose(item,value:value,revision:3))
        XCTAssertFalse(store.choose(item,value:value,revision:3))
        try await store.flush(item,revision:3,current:{ true },write:{ _ in
            XCTFail("Two taps cancel"); return value
        },settled:{ _ in XCTFail("No completion is expected") })
        var live = true
        XCTAssertTrue(store.choose(item,value:value,revision:3))
        try await store.flush(item,revision:3,current:{ live },write:{ _ in
            live = false
            return .init(false,4)
        },settled:{ _ in XCTFail("Logged out") })
        XCTAssertEqual(store.visible(item,value:value,revision:3),value)
    }
}
