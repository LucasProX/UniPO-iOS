import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import UniPOCore

final class ChatViewportTests: XCTestCase {
    @MainActor func testIndependentSheetsKeepReceiptsPausedUntilAllAreClosed() async {
        let chat = ChatCovers(), other = ChatCovers()
        let profile = UUID(), importer = UUID()
        chat.set(profile, shown: true)
        chat.set(importer, shown: true)
        chat.set(profile, shown: true)
        chat.set(profile, shown: false)
        chat.set(profile, shown: false)
        XCTAssertTrue(chat.obscured)
        XCTAssertFalse(other.obscured)
        chat.set(importer, shown: false)
        XCTAssertFalse(chat.obscured)
    }

    func testKeyboardChangesVisibleRowsWithoutMovingMessages() {
        let frames: [Int64: CGRect] = [
            0: .init(x: 0, y: 519, width: 1, height: 1),
            7: .init(x: 4, y: 70, width: 220, height: 60),
            8: .init(x: 4, y: 160, width: 190, height: 100),
            9: .init(x: 4, y: 420, width: 160, height: 64)
        ]
        let open = DirectViewport(frames, height: 530)
        XCTAssertTrue(open.following)
        XCTAssertEqual(open.readable, [7, 8, 9])
        let keyboard = DirectViewport(frames, height: 219)
        XCTAssertFalse(keyboard.following)
        XCTAssertEqual(keyboard.readable, [7])
        XCTAssertEqual(keyboard.first, 7)
        XCTAssertEqual(keyboard.last, 8)
        XCTAssertEqual(DirectViewport(frames, height: 220).readable, [7, 8])
    }

    func testLongMessagesNeedVisibleContentAndUnmeasuredViewsCannotRead() {
        let frames: [Int64: CGRect] = [21: .init(x: 12, y: -230, width: 211, height: 590)]
        XCTAssertEqual(DirectViewport(frames, height: 250).readable, [21])
        XCTAssertTrue(DirectViewport(frames, height: 0).readable.isEmpty)
        XCTAssertTrue(DirectViewport(frames, height: .infinity).readable.isEmpty)
        XCTAssertTrue(DirectViewport(frames, height: .nan).readable.isEmpty)
    }

    func testGroupAutoScrollToleranceDoesNotAcknowledgeHiddenMessages() {
        XCTAssertTrue(RoomViewport(end: 450, height: 450).atEnd)
        XCTAssertFalse(RoomViewport(end: 450, height: 414).atEnd)
        XCTAssertTrue(RoomViewport(end: 450, height: 414).following)
        XCTAssertFalse(RoomViewport(end: 450, height: 270).following)
        XCTAssertFalse(RoomViewport(end: 0, height: 380).atEnd)
        XCTAssertFalse(RoomViewport(end: .infinity, height: 380).atEnd)
        XCTAssertFalse(RoomViewport(end: 1, height: 0).atEnd)
    }
}
