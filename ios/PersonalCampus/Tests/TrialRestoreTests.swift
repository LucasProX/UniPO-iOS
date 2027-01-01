import Foundation
import XCTest
@testable import UniPOCore

final class TrialRestoreTests: XCTestCase {
    private func previousClass(_ directory: URL) -> TrialCampus {
        let old = TrialCampus(directory:directory)
        old.state["trialClassmates1"] = nil
        old.state["people"] = old.rows("people").filter { !(12...18).contains($0.localID()) }
        old.state["posts"] = old.rows("posts").filter { $0.localID() != 123 }
        old.state["comments"] = old.rows("comments").filter { !(206...213).contains($0.localID()) }
        for id in 12...18 { old.state["checks:\(id)"] = nil }
        old.change("people",id:1) {
            $0["nickname"] = "林屿"
            $0["avatarUrl"] = "sample:ocean"
            $0["bio"] = "在写代码，也在收集日落。"
        }
        old.change("people",id:2) {
            $0["nickname"] = "小满同学"
            $0["avatarUrl"] = "sample:flower"
            $0["bio"] = "周末拿相机散步，有空就去猫社。"
        }
        old.change("posts",id:111) {
            $0["title"] = "图书馆的三位监考老师"
            $0["content"] = "期末周，图书馆门口的三位监考老师都到齐了。你们觉得哪位最严格？"
            $0["labels"] = ["青岚猫猫图鉴"]
        }
        old.change("posts",id:109) {
            $0["title"] = "今天的晚霞"
            $0["content"] = "下课走到操场，刚好赶上了今天最后一班日落。"
            $0["images"] = ["sample:sunset"]
            $0["labels"] = ["摄影"]
        }
        old.change("comments",id:201) {
            $0["authorId"] = 1
            $0["content"] = "中间那位，已经盯着我写完两页了。"
        }
        old.change("comments",id:203) { $0["authorId"] = 6 }
        old.change("trialLines",id:877) { $0["content"] = "那我带三脚架，咱们在湖边会合。" }
        old.change("trialDirect",id:891) { $0["content"] = "你的高数还在吗？想连错题本一起收。" }
        old.change("trialRooms",id:861) { room in
            var notice = room.trMap("notice")
            notice["authorId"] = nil
            notice["author"] = "小满同学"
            room["notice"] = notice
        }
        old.change("trialNotifications",id:894) {
            $0["actorId"] = nil
            $0["title"] = "小满同学想和你面交"
            $0["type"] = "MARKET_MEET"
            $0["target"] = "unipo://market/802/meetings"
        }
        return old
    }

    func testMorningCommutePreservesChangedPhotosAndPersonalHeaders() throws {
        for changed in [false,true] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:dir) }
            let old = previousClass(dir)
            old.change("people",id:6) { $0["backgroundUrl"] = "/api/media/101073/content" }
            old.change("people",id:9) { $0["backgroundUrl"] = nil }
            if changed { old.change("posts",id:109) { $0["images"] = ["sample:rain"] } }
            try old.save()
            let restored = TrialCampus(directory:dir)
            let daily = try XCTUnwrap(restored.visiblePost(109))
            XCTAssertEqual(daily["images"] as? [String], [changed ? "sample:rain" : "sample:gold"])
            XCTAssertEqual(daily.localText("title"), changed ? "今天的晚霞" : "早八唯一的好处")
            XCTAssertEqual(restored.person(6).localText("backgroundUrl"),"/api/media/101073/content")
            XCTAssertNil(restored.person(9)["backgroundUrl"])
        }
    }

    func testClassmatesUpgradeFillsOnlyUntouchedSamplesAndDoesNotRepeat() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = previousClass(dir)
        _ = try old.activate(6)
        old.change("people",id:1) { $0["bio"] = "这条是我填的" }
        old.change("people",id:2) { $0["showLevel"] = false; $0["selectedPin"] = "NONE" }
        old.change("comments",id:204) { $0["status"] = "deleted" }
        old.change("posts",id:110) { $0["editedAt"] = old.iso(); $0["title"] = "改过的标题" }
        old.change("posts",id:109) { $0["status"] = "deleted" }
        old.change("trialLines",id:872) { $0["withdrawn"] = true; $0["content"] = "" }
        old.change("trialDirect",id:892) { $0["content"] = "单独约好了" }
        old.state["seen:6"] = ["P:111"]
        try old.save()

        let c = TrialCampus(directory:dir)
        XCTAssertEqual(c.who,6)
        XCTAssertTrue(c.state.localFlag("trialClassmates1"))
        XCTAssertEqual(c.roster().count,19)
        XCTAssertEqual(c.person(1).localText("bio"),"这条是我填的")
        XCTAssertEqual(c.person(1).localText("avatarUrl"),"sample:ocean")
        XCTAssertEqual(c.person(2).localText("nickname"),"77")
        XCTAssertEqual(c.person(2).localText("avatarUrl"),"sample:pfp2")
        XCTAssertEqual(c.person(2).localText("selectedPin"),"NONE")
        XCTAssertFalse(c.person(2).localFlag("showLevel"))
        XCTAssertEqual(c.state["seen:6"] as? [String],["P:111"])
        XCTAssertEqual(c.visiblePost(111)?.localText("title"),"图二你下来")
        XCTAssertNil(c.visiblePost(111)?["labels"])
        XCTAssertEqual(c.visiblePost(110)?.localText("title"),"改过的标题")
        XCTAssertNil(c.visiblePost(109))
        XCTAssertEqual(c.visiblePost(123)?.localID("authorId"),17)
        XCTAssertEqual(c.trFind("comments",201)?.localID("authorId"),1)
        XCTAssertEqual(c.trFind("comments",201)?.localText("content"),"所以最后谁先走的")
        XCTAssertFalse(c.visibleComments(111).contains { $0.localID() == 204 })
        XCTAssertEqual(c.trFind("trialLines",872)?.localText("content"),"")
        XCTAssertEqual(c.trFind("trialLines",877)?.localText("content"),"那我带三脚架，谁有手机夹")
        XCTAssertEqual(c.trFind("trialDirect",891)?.localText("content"),"高数还在吗 错题本也一起出吗")
        XCTAssertEqual(c.trFind("trialDirect",892)?.localText("content"),"单独约好了")
        let viewer = try c.activate(1)
        let detail: RoomDetail = try c.perform(.init("groups/861"),token:viewer.token)
        XCTAssertEqual(detail.notice?.author,"77")
        let notices: AppNotificationPage = try c.perform(.init("notifications"),token:viewer.token)
        let original = try XCTUnwrap(notices.items.first { $0.id == 894 })
        XCTAssertEqual(original.title,"77 咨询了你的闲置")
        XCTAssertEqual(original.destination,.market(802))
        c.state["posts"] = c.rows("posts").filter { $0.localID() != 123 }
        c.state["comments"] = c.rows("comments").filter { $0.localID() != 206 }
        c.change("people",id:2) { $0["nickname"] = "自己取的" }
        try c.save()
        let again = TrialCampus(directory:dir)
        XCTAssertEqual(again.person(2).localText("nickname"),"自己取的")
        XCTAssertNil(again.visiblePost(123))
        XCTAssertNil(again.trFind("comments",206))
        XCTAssertEqual(again.roster().count,19)
    }

    func testClassmatesUpgradeRespectsExistingIdsAndOtherAccounts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = previousClass(dir)
        var existing = old.person(3)
        existing["id"] = 17
        existing["uid"] = "QY1016"
        existing["publicUid"] = "QY1016"
        existing["nickname"] = "本机原有的用户"
        old.state["people"] = old.rows("people") + [existing]
        old.change("people",id:2) { $0["avatarUrl"] = "/api/media/100333/content" }
        old.change("people",id:1) { $0["uid"] = "other"; $0["publicUid"] = "other" }
        try old.save()
        let foreign = TrialCampus(directory:dir)
        XCTAssertEqual(foreign.person(1).localText("nickname"),"林屿")
        XCTAssertTrue(foreign.person(12).isEmpty)
        XCTAssertFalse(foreign.state.localFlag("trialClassmates1"))
        _ = try foreign.activate(3)
        let c = TrialCampus(directory:dir)
        XCTAssertEqual(c.person(1).localText("nickname"),"林屿")
        XCTAssertEqual(c.person(2).localText("avatarUrl"),"/api/media/100333/content")
        XCTAssertEqual(c.person(17).localText("nickname"),"本机原有的用户")
        XCTAssertNil(c.visiblePost(123))
        XCTAssertTrue(c.person(16).isEmpty)
        XCTAssertEqual(c.roster().filter { $0.uid == "QY1016" }.count,1)
    }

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
