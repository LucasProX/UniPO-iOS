import Foundation
import XCTest
@testable import UniPOCore

final class TrialPostReferenceTests: XCTestCase {
    private func beforeAlbum(_ directory: URL) -> TrialCampus {
        let campus = TrialCampus(directory:directory)
        campus.state["photoEdition2"] = nil
        campus.state["posts"] = campus.rows("posts").filter { $0.localID() <= 111 }
        campus.state["comments"] = campus.rows("comments").filter { $0.localID("postId") <= 111 }
        return campus
    }

    func testAlbumUsesRenamedActivityAndStopsLinkingAfterCancellation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = beforeAlbum(dir)
        let organizer = try old.activate(4)
        let changed: ActivityView = try old.perform(.init("activities/701","PUT",[],
            ["version":1,"title":"西桥摄影展"]),token:organizer.token)
        XCTAssertEqual(changed.version,2)
        let updated = TrialCampus(directory:dir)
        let owner = try updated.activate(10)
        let album: PostView = try updated.perform(.init("posts/115"),token:owner.token)
        XCTAssertEqual(album.activity?.title,"西桥摄影展")
        let edited: PostView = try updated.perform(.init("posts/115","PUT",[],
            ["title":"我想找这张照片的作者","activityId":701]),token:owner.token)
        XCTAssertEqual(edited.activity?.id,701)
        let manager = try updated.activate(4)
        let cancelled: ActivityView = try updated.perform(.init("activities/701/cancel","POST",[],
            ["version":2,"reason":"展厅临时维护，活动取消"]),token:manager.token)
        XCTAssertEqual(cancelled.phase,"CANCELLED")
        let reopened = TrialCampus(directory:dir)
        let viewer = try reopened.activate(1)
        let post: PostView = try reopened.perform(.init("posts/115"),token:viewer.token)
        XCTAssertEqual(post.title,edited.title)
        XCTAssertEqual(post.images,edited.images)
        XCTAssertNil(post.activity)
        let linked: [PostView] = try reopened.perform(.init("posts/linked","GET",
            [URLQueryItem(name:"activityId",value:"701")]),token:viewer.token)
        XCTAssertTrue(linked.isEmpty)
        XCTAssertThrowsError(try reopened.perform(.init("posts","POST",[],
            ["title":"过期活动","activityId":701]),token:viewer.token,as:PostView.self))
    }

    func testCancelledOrMissingActivityIsNotAddedDuringUpgrade() throws {
        for missing in [false,true] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:dir) }
            let old = beforeAlbum(dir)
            if missing {
                old.state["trialEvents"] = old.rows("trialEvents").filter { $0.localID() != 701 }
            } else {
                old.change("trialEvents",id:701) { $0["cancelled"] = true; $0["version"] = 2 }
            }
            try old.save()
            let updated = TrialCampus(directory:dir)
            let post = try XCTUnwrap(updated.trFind("posts",115))
            XCTAssertNil(post["activity"])
            XCTAssertEqual(post["images"] as? [String],["sample:eventgallery"])
            XCTAssertEqual(updated.visibleComments(115).count,1)
        }
    }

    func testLegacyFileCardRereadsMembershipAcrossEditsSwitchesAndRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = beforeAlbum(dir)
        let url = "unipo://circle/811/file/831"
        old.change("posts",id:101) { row in
            row["attachment"] = ["kind":"FILE","url":url,"title":"旧文件标题","fileName":"旧文件名.md",
                                 "coverUrl":"sample:orange","detail":"旧的私密信息"] as TrialRow
        }
        try old.save()
        let campus = TrialCampus(directory:dir)
        let member = try campus.activate(1)
        let original: PostView = try campus.perform(.init("posts/101"),token:member.token)
        let card = try XCTUnwrap(original.attachment)
        XCTAssertEqual(card.fileName,"二分查找练习清单.md")
        XCTAssertNil(card.coverUrl)
        let outside = try campus.activate(2)
        let feed: PostPage = try campus.perform(.init("posts/site"),token:outside.token)
        let entry = try XCTUnwrap(feed.items.first { $0.id == 101 })
        XCTAssertNil(entry.attachment)
        let owner = try campus.activate(1)
        let path = "circles/811/membership"
        let left: CampusCircle = try campus.perform(.init(path,"PUT",
            [URLQueryItem(name:"joined",value:"false")]),token:owner.token)
        XCTAssertFalse(left.joined)
        let reopened = TrialCampus(directory:dir)
        let session = try reopened.activate(1)
        let hidden: PostView = try reopened.perform(.init("posts/101"),token:session.token)
        XCTAssertNil(hidden.attachment)
        XCTAssertThrowsError(try reopened.perform(.init("posts/101","PUT",[],
            ["attachmentUrl":url]),token:session.token,as:PostView.self))
        let updated: PostView = try reopened.perform(.init("posts/101","PUT",[],
            ["content":"新正文也不应带出旧文件名"]),token:session.token)
        XCTAssertNil(updated.attachment)
        let joined: CampusCircle = try reopened.perform(.init(path,"PUT",
            [URLQueryItem(name:"joined",value:"true")]),token:session.token)
        XCTAssertTrue(joined.joined)
        let visible: PostView = try reopened.perform(.init("posts/101"),token:session.token)
        XCTAssertEqual(visible.content,updated.content)
        XCTAssertEqual(visible.attachment,card)
        let detached: PostView = try reopened.perform(.init("posts/101","PUT",[],
            ["attachmentUrl":""]),token:session.token)
        XCTAssertNil(detached.attachment)
    }

    func testLinkedPostFollowsCurrentTextBlockAndDeletionWithoutStoringItsPreview() throws {
        let campus = TrialCampus(directory:nil)
        let first = try campus.activate(1)
        let url = "unipo://post/111"
        let saved: PostView = try campus.perform(.init("posts","POST",[],
            ["content":"来看看这条","attachmentUrl":url]),token:first.token)
        let ref = try XCTUnwrap(campus.trFind("posts",saved.id)?["attachment"] as? TrialRow)
        XCTAssertEqual(Set(ref.keys),["url"])
        XCTAssertNotNil(saved.attachment?.coverUrl)
        let second = try campus.activate(2)
        let _: PostView = try campus.perform(.init("posts/111","PUT",[],
            ["title":"改过的标题","content":"新的说明","images":["sample:lakewalk"]]),token:second.token)
        let owner = try campus.activate(1)
        let path = "posts/\(saved.id)"
        let changed: PostView = try campus.perform(.init(path),token:owner.token)
        let direct: CampusAttachment = try campus.perform(.init("posts/card","GET",
            [URLQueryItem(name:"url",value:url)]),token:owner.token)
        XCTAssertEqual(changed.attachment,direct)
        XCTAssertEqual(direct.title,"改过的标题")
        XCTAssertEqual(direct.coverUrl,"sample:lakewalk")
        let _: [String:Bool] = try campus.perform(.init("users/QY102/block","POST"),token:owner.token)
        let blocked: PostView = try campus.perform(.init(path),token:owner.token)
        XCTAssertNil(blocked.attachment)
        let _: [String:Bool] = try campus.perform(.init("users/QY102/block","DELETE"),token:owner.token)
        let author = try campus.activate(2)
        let _: Bool = try campus.perform(.init("posts/111","DELETE"),token:author.token)
        let back = try campus.activate(1)
        let deleted: PostView = try campus.perform(.init(path),token:back.token)
        XCTAssertNil(deleted.attachment)
        XCTAssertEqual(deleted.content,saved.content)
    }

    func testSelfReferenceStaysHiddenAndLegacyCyclesStopAtOneHop() throws {
        let campus = TrialCampus(directory:nil)
        let session = try campus.activate(1)
        let url = "unipo://post/101"
        let legacy: TrialRow = ["kind":"POST","url":url,"title":"旧标题","coverUrl":"sample:grey"]
        campus.change("posts",id:101) { $0["attachment"] = legacy }
        let own: PostView = try campus.perform(.init("posts/101"),token:session.token)
        XCTAssertNil(own.attachment)
        XCTAssertThrowsError(try campus.perform(.init("posts/101","PUT",[],
            ["attachmentUrl":url]),token:session.token,as:PostView.self))
        campus.change("posts",id:111) { $0["attachment"] = legacy }
        campus.change("posts",id:101) { $0["attachment"] = ["url":"unipo://post/111"] as TrialRow }
        let first: PostView = try campus.perform(.init("posts/101"),token:session.token)
        let second: PostView = try campus.perform(.init("posts/111"),token:session.token)
        XCTAssertEqual(first.attachment?.title,second.title)
        XCTAssertEqual(second.attachment?.title,first.title)
        XCTAssertNil(second.attachment?.coverUrl)
    }
}
