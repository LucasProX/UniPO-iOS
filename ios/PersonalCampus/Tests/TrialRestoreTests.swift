import Foundation
import XCTest
@testable import UniPOCore

final class TrialRestoreTests: XCTestCase {
    func testUnreadableCampusStaysClosedUntilActivationCanReadTheOriginalFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let file = dir.appendingPathComponent("campus.json")
        let source = TrialCampus(directory:dir)
        let previous = try source.activate(2)
        let edited: UserProfile = try source.perform(.init("users/me","PUT",[],
            ["nickname":"换过名字的同学","avatarUrl":"sample:lake"]),token:previous.token)
        let _: Bool = try source.perform(.init("posts/111","DELETE"),token:previous.token)
        let saved = try Data(contentsOf:file)
        let broken = Data(saved.prefix(saved.count / 2))
        try broken.write(to:file,options:.atomic)

        let reopened = TrialCampus(directory:dir)
        XCTAssertTrue(reopened.roster().isEmpty)
        XCTAssertTrue(reopened.rows("posts").isEmpty)
        XCTAssertThrowsError(try reopened.activate())
        XCTAssertThrowsError(try reopened.activate(1))
        XCTAssertThrowsError(try reopened.save())
        XCTAssertThrowsError(try reopened.perform(.init("users/me"),token:previous.token,as:UserProfile.self))
        let image = try XCTUnwrap(TrialMedia.sampleURL("lake"))
        XCTAssertThrowsError(try reopened.download(image,token:nil))
        XCTAssertThrowsError(try reopened.download(image,token:previous.token))
        XCTAssertEqual(try Data(contentsOf:file),broken)

        // A missing file during recovery must not trigger first-install seeding.
        try FileManager.default.removeItem(at:file)
        XCTAssertThrowsError(try reopened.activate())
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
        XCTAssertTrue(reopened.roster().isEmpty)
        try saved.write(to:file,options:.atomic)
        let back = try reopened.activate()
        XCTAssertEqual(back.user.id,2)
        XCTAssertEqual(back.user.nickname,edited.nickname)
        XCTAssertEqual(back.user.avatarUrl,edited.avatarUrl)
        XCTAssertNotEqual(back.token,previous.token)
        XCTAssertNil(reopened.visiblePost(111))
        XCTAssertEqual(reopened.roster().first { $0.id == 2 }?.name,edited.nickname)
        XCTAssertThrowsError(try reopened.perform(.init("users/me"),token:previous.token,as:UserProfile.self))
        XCTAssertThrowsError(try reopened.download(image,token:previous.token))
        let profile: UserProfile = try reopened.perform(.init("users/me"),token:back.token)
        XCTAssertEqual(profile.nickname,edited.nickname)
        XCTAssertEqual(try Data(contentsOf:file),saved)
    }

    func testInvalidProfileCannotTriggerMigrationOrProduceAnIdentity() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = TrialCampus(directory:dir)
        old.state["photoEdition2"] = nil
        old.state["trialPassportHistory"] = nil
        old.change("people",id:2) { $0["nickname"] = nil }
        try old.save()
        let file = dir.appendingPathComponent("campus.json")
        let before = try Data(contentsOf:file)
        let invalid = TrialCampus(directory:dir)
        XCTAssertTrue(invalid.roster().isEmpty)
        XCTAssertThrowsError(try invalid.activate(1))
        XCTAssertThrowsError(try invalid.save())
        XCTAssertEqual(try Data(contentsOf:file),before)
    }

    func testExistingCampusPhotosDoNotCountAsAnEmptyFirstInstall() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let photos = dir.appendingPathComponent("photos")
        try FileManager.default.createDirectory(at:photos,withIntermediateDirectories:true)
        let photo = photos.appendingPathComponent("100023")
        let marker = Data("已有照片".utf8)
        try marker.write(to:photo)
        let missing = TrialCampus(directory:dir)
        XCTAssertTrue(missing.roster().isEmpty)
        XCTAssertThrowsError(try missing.activate())
        XCTAssertFalse(FileManager.default.fileExists(atPath:dir.appendingPathComponent("campus.json").path))
        XCTAssertEqual(try Data(contentsOf:photo),marker)
    }
}
