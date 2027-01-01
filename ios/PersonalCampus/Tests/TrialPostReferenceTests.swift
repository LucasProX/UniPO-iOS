import Foundation
import XCTest
@testable import UniPOCore

final class TrialPostReferenceTests: XCTestCase {
    private func joinPickup(_ campus: TrialCampus, _ student: Int64, joined: Bool = true) throws -> WallTeam {
        let viewer = try campus.activate(student)
        let query = [URLQueryItem(name:"joined",value:String(joined))]
        return try campus.perform(.init("wall/105/team","PUT",query),token:viewer.token)
    }

    private func pickupInquiry(_ campus: TrialCampus, _ session: AuthSession, to peer: Int64,
                               post: Int64 = 105) throws -> ConversationView {
        let request: TrialRow = ["peerUid":campus.person(peer).localText("uid"),"sourceType":"POST","sourceId":post]
        return try campus.perform(.init("messages/conversations","POST",[],request),token:session.token)
    }

    func testMeetupHostMayContactActiveMembersAndWaitlistButDepartureInvalidatesTheDraft() throws {
        let campus = TrialCampus(directory:nil)
        let visitor = try campus.activate(1)
        let inbound = try pickupInquiry(campus,visitor,to:3)
        XCTAssertEqual(inbound.draftSource?.intent,.post(105))
        let organizer = try campus.activate(3)
        XCTAssertThrowsError(try pickupInquiry(campus,organizer,to:1))
        XCTAssertEqual(try joinPickup(campus,1).membership,"GOING")
        XCTAssertEqual(try joinPickup(campus,2).membership,"GOING")
        XCTAssertEqual(try joinPickup(campus,6).membership,"WAITING")
        let attendee = try campus.activate(1)
        XCTAssertThrowsError(try pickupInquiry(campus,attendee,to:6))
        let host = try campus.activate(3)
        XCTAssertEqual(try pickupInquiry(campus,host,to:1).id,inbound.id)
        let waiting = try pickupInquiry(campus,host,to:6)
        XCTAssertEqual(waiting.peer.id,6)
        XCTAssertEqual(waiting.draftSource?.postKind,"BUDDY")
        let path = "messages/conversations/\(waiting.id)/messages"
        let body: TrialRow = ["content":"有人退出时会站内通知。","sourceType":"POST","sourceId":105]
        let sent: MessageView = try campus.perform(.init(path,"POST",[],body),token:host.token)
        XCTAssertEqual(sent.source?.intent,.post(105))

        XCTAssertEqual(try joinPickup(campus,6,joined:false).membership,"NONE")
        let again = try campus.activate(3)
        XCTAssertThrowsError(try pickupInquiry(campus,again,to:6))
        XCTAssertThrowsError(try campus.perform(.init(path,"POST",[],body),token:again.token,as:MessageView.self))
        for user in [Int64(3),6] {
            let session = try campus.activate(user)
            let old: MessagePage = try campus.perform(.init(path + "/page"),token:session.token)
            XCTAssertEqual(old.items.map(\.id),[sent.id])
            XCTAssertEqual(old.items.first?.source?.intent,.post(105))
        }
    }

    func testMeetupContactRequiresCurrentVisibilityAndCannotReuseAnUnrelatedRoster() throws {
        let campus = TrialCampus(directory:nil)
        let team = try joinPickup(campus,2)
        let host = try campus.activate(3)
        let chat = try pickupInquiry(campus,host,to:2)
        let path = "messages/conversations/\(chat.id)/messages"
        let body: TrialRow = ["content":"东区篮球场见","sourceType":"POST","sourceId":105]
        let sent: MessageView = try campus.perform(.init(path,"POST",[],body),token:host.token)
        // Post 110 has the same author and student 1 is in the same major.
        // A stale roster cannot turn an ordinary question into a meetup.
        campus.state["wall-team:110"] = [["id":1,"state":"GOING"]] as [TrialRow]
        XCTAssertThrowsError(try pickupInquiry(campus,host,to:1,post:110))
        campus.change("wall-team:105",id:2) { $0["state"] = "LEFT" }
        XCTAssertThrowsError(try pickupInquiry(campus,host,to:2))
        campus.change("wall-team:105",id:2) { $0["state"] = nil }
        campus.state["blocks"] = [["from":2,"to":3]]
        XCTAssertThrowsError(try pickupInquiry(campus,host,to:2))
        XCTAssertThrowsError(try campus.perform(.init(path + "/page"),token:host.token,as:MessagePage.self))
        campus.state["blocks"] = [TrialRow]()
        campus.change("people",id:2) { $0["schoolId"] = 2 }
        XCTAssertThrowsError(try pickupInquiry(campus,host,to:2))
        campus.change("people",id:2) { $0["schoolId"] = 1 }
        campus.change("posts",id:105) { $0["board"] = "major" }
        XCTAssertThrowsError(try pickupInquiry(campus,host,to:2))
        let hidden: MessagePage = try campus.perform(.init(path + "/page"),token:host.token)
        XCTAssertEqual(hidden.items.first?.id,sent.id)
        XCTAssertNil(hidden.items.first?.source)
        campus.change("posts",id:105) { $0["board"] = "school" }
        let cancelled: WallCard = try campus.perform(.init("wall/105","PUT",[],
            ["action":"CANCEL","version":team.wall.version]),token:host.token)
        XCTAssertEqual(cancelled.state,"CANCELLED")
        XCTAssertThrowsError(try pickupInquiry(campus,host,to:2))
        XCTAssertThrowsError(try campus.perform(.init(path,"POST",[],body),token:host.token,as:MessageView.self))
        let old: MessagePage = try campus.perform(.init(path + "/page"),token:host.token)
        XCTAssertEqual(old.items.first?.source?.intent,.post(105))
        campus.change("posts",id:105) { $0["status"] = "deleted" }
        let deleted: MessagePage = try campus.perform(.init(path + "/page"),token:host.token)
        XCTAssertEqual(deleted.items.first?.content,sent.content)
        XCTAssertNil(deleted.items.first?.source)
    }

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
