import Foundation
import XCTest
@testable import UniPOCore

final class MarketDraftTests: XCTestCase {
    func testAddressIsOptionalAndExistingValueCanBeClearedWithoutLosingTheRest() {
        var draft = MarketDraft(nil)
        draft.title = "台灯"
        draft.detail = "夹式"
        draft.images = [.init(uploaded: 18)]
        draft.price = "13"
        XCTAssertNil(draft.warning)
        XCTAssertFalse(draft.hasPreviousLocation)
        XCTAssertEqual(draft.publishedLocation, "校内")
        draft.location = " 图书馆 "
        XCTAssertTrue(draft.hasPreviousLocation)
        XCTAssertEqual(draft.publishedLocation, "图书馆")
        draft.location = "   "
        XCTAssertEqual(draft.publishedLocation, "校内")
        XCTAssertEqual(draft.images.first?.uploaded, 18)
        XCTAssertNil(draft.warning)
    }

    func testDiscardDoesNotReplaceStoredPhotosAndChangedDraftSurvivesLateReceipt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let store = MarketDraftStore(folder:folder)
        let server = try XCTUnwrap(URL(string:"https://school.invalid/api/v1"))
        let space = PrivateNotebook.Space(owner:7,school:6,server:server)
        var original = MarketDraft(nil)
        original.title = "自行车"
        original.images = [.init(jpeg:Data([1])), .init(jpeg:Data([2]))]
        let baseline = try await store.save(original,in:space,previous:nil)
        var input = baseline
        input.images.swapAt(0,1)
        input.images[0].uploaded = 41
        input.title = "折叠车"
        // A picker result or partial upload only changes this presentation.
        let reopened = try await store.read(space)
        XCTAssertEqual(reopened,baseline)
        XCTAssertNil(reopened?.images.first?.uploaded)
        XCTAssertEqual(reopened?.images.first?.jpeg,Data([1]))
        let saved = try await store.save(input,in:space,previous:baseline.version)
        XCTAssertNotEqual(saved.key,baseline.key)
        XCTAssertEqual(saved.images, input.images)
        do { try await store.remove(space,version:baseline.version); XCTFail() }
        catch CocoaError.fileWriteFileExists {}
        let afterReceipt = try await store.read(space)
        XCTAssertEqual(afterReceipt,saved)
        let retry = try await store.save(saved,in:space,previous:saved.version)
        XCTAssertEqual(retry.key,saved.key)
        XCTAssertEqual(retry.images,saved.images)
    }

    func testLegacyDraftAndLateReceiptStayInOriginalSchoolAndRevision() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let store = MarketDraftStore(folder:folder)
        let server = try XCTUnwrap(URL(string:"https://school.invalid/api/v1"))
        let a = PrivateNotebook.Space(owner:7,school:6,server:server)
        let b = PrivateNotebook.Space(owner:7,school:8,server:server)
        var first = MarketDraft(nil)
        first.title = "甲校教材"
        first.location = "甲校图书馆"
        first.images = [.init(jpeg:Data([1,2,3]))]
        let file = try await store.file(a)
        XCTAssertEqual(file.lastPathComponent,"\(a.server)-7-6.plist")
        try PropertyListEncoder().encode(first).write(to:file)
        let restored = try await store.read(a)
        XCTAssertEqual(restored,first)
        let empty = try await store.read(b)
        XCTAssertNil(empty)
        var other = MarketDraft(nil)
        other.title = "乙校课本"
        let saved = try await store.save(other,in:b,previous:nil)
        let pending = try await store.save(first,in:a,previous:first.version)
        XCTAssertEqual(pending.key,first.key)
        XCTAssertNotEqual(pending.version,first.version)
        var edited = pending
        edited.location = "甲校西门"
        let newer = try await store.save(edited,in:a,previous:pending.version)
        XCTAssertNotEqual(newer.key,pending.key)
        do { try await store.remove(a,version:pending.version); XCTFail() }
        catch CocoaError.fileWriteFileExists {}
        do { _ = try await store.save(pending,in:a,previous:pending.version); XCTFail() }
        catch CocoaError.fileWriteFileExists {}
        let left = try await store.read(a), right = try await store.read(b)
        XCTAssertEqual(left,newer)
        XCTAssertEqual(left?.images.first?.jpeg,Data([1,2,3]))
        XCTAssertEqual(right,saved)
        try await store.remove(a,version:newer.version)
        let deleted = try await store.read(a)
        XCTAssertNil(deleted)
        await store.erase(owner:7,server:server)
        let cleared = try await store.read(b)
        XCTAssertNil(cleared)
    }
}
