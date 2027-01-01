import Foundation
import XCTest
@testable import UniPOCore

final class TrialCampusTests: XCTestCase {
    /// The design review uses the same public fields, real badge choices and
    /// sample photos as the app. Never read the device's persisted campus.
    func testDesignReviewUsesVisibleTrialRows() throws {
        let campus = TrialCampus(directory:nil)
        _ = try campus.activate(1)
        let people = campus.rows("people").map { person -> TrialRow in
            let id = person.localID()
            var entry: TrialRow = ["id":id,"name":person.localText("nickname"),"avatar":person.localText("avatarUrl")]
            if let card = campus.trialVisiblePlate(id) {
                entry["level"] = card["level"]
                entry["badge"] = card["badge"]
                entry["badgeTitle"] = card["badgeTitle"]
            }
            return entry
        }
        XCTAssertEqual(people.first(where: { $0.localID() == 2 })?.localText("badge"), "LUNA")
        XCTAssertEqual(people.first(where: { $0.localID() == 3 })?.localText("badge"), "WEEK")
        let posts = try [111,123,110,119,109,118,117,116,115,114,113,112].map { raw -> TrialRow in
            let row = try XCTUnwrap(campus.visiblePost(Int64(raw)))
            return row.filter { ["id","title","authorId","content","images","labels","guideTitle","tags",
                                 "commentCount","shareCount","likeCount","favoriteCount"].contains($0.key) }
        }
        let lines = campus.rows("trialLines").filter { $0.localID("groupId") == 861 }.map { line in
            line.filter { ["id","groupId","authorId","content","fileName","replyTo"].contains($0.key) }
        }
        let events = campus.rows("trialEvents").map { event in
            event.filter { ["id","title","location","coverUrl"].contains($0.key) }
        }
        XCTAssertEqual(posts.count,12)
        let commute = try XCTUnwrap(campus.visiblePost(109))
        let topic = try XCTUnwrap(campus.trFind("trialTopics",822))
        let eveningID = try XCTUnwrap(topic.trIDs("imageIds").first)
        XCTAssertEqual(commute.localID("authorId"),7)
        XCTAssertEqual(topic.localID("authorId"),2)
        XCTAssertEqual(commute["images"] as? [String],["sample:gold"])
        XCTAssertEqual(campus.trPhoto(eveningID),"sample:sunset")
        XCTAssertEqual(topic.localID("fileId"),832)
        XCTAssertNotEqual(campus.person(6).localText("backgroundUrl"),campus.person(9).localText("backgroundUrl"))
        XCTAssertNil(campus.person(1)["backgroundUrl"])
        XCTAssertEqual(lines.count,4)
        XCTAssertEqual(events.count,8)
        #if os(Windows)
        if ProcessInfo.processInfo.environment["UNIPO_DESIGN_EVIDENCE"] == "1" {
            let data = try JSONSerialization.data(withJSONObject:[
                "people":people,"posts":posts,"lines":lines,"events":events
            ],options:.sortedKeys)
            print("UniPO-Offline-Design " + data.base64EncodedString())
        }
        #endif
    }

    func testOfflineCampusMomentsDecodeAcrossFeedDetailAndActivityPhotos() throws {
        let campus = TrialCampus(directory:nil)
        let session = try campus.activate(1)
        let feed: PostPage = try campus.perform(.init("posts/site"),token:session.token)
        XCTAssertTrue(Set(112...119).isSubset(of:Set(feed.items.map { Int($0.id) })))
        for id in 111...119 {
            let post: PostView = try campus.perform(.init("posts/\(id)"),token:session.token)
            XCTAssertFalse(campus.visibleComments(post.id).isEmpty)
            if id == 115 { XCTAssertEqual(post.activity?.id,701) }
            if id == 117 { XCTAssertEqual(post.wall?.kind,"QUESTION") }
        }
        for row in campus.rows("trialEvents") {
            let cover = row.localText("coverUrl")
            XCTAssertTrue(cover.hasPrefix("sample:"))
            XCTAssertGreaterThan(try TrialMedia.scene(String(cover.dropFirst(7))).0.count, 100)
        }
        let other = try campus.activate(8)
        XCTAssertThrowsError(try campus.perform(.init("posts/117"), token:other.token, as:PostView.self))
    }

    func testLetterWallShowsPublishedExamplesForEveryMood() throws {
        let campus = TrialCampus(directory:nil)
        let session = try campus.activate(1)
        let all: CommunityPage<PostView> = try campus.perform(.init("posts/letters"), token:session.token)
        XCTAssertEqual(all.items.map(\.id), [106,122,121,120])
        for stamp in LetterStamp.allCases {
            let request = TrialRequest("posts/letters","GET",[URLQueryItem(name:"mood",value:stamp.rawValue)])
            let filtered: CommunityPage<PostView> = try campus.perform(request,token:session.token)
            XCTAssertEqual(filtered.items.count,1)
            let entry = try XCTUnwrap(filtered.items.first)
            XCTAssertEqual(entry.status,"published")
            XCTAssertEqual(entry.stamp,stamp)
            XCTAssertTrue(entry.isLetter)
            XCTAssertEqual(all.items.first(where: { $0.stamp == stamp })?.id,entry.id)
        }
    }

    func testLetterUpgradeDoesNotRestoreDeletedPostsOrOverwriteEdits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let prior = TrialCampus(directory:dir)
        _ = try prior.activate(7)
        XCTAssertTrue(prior.state.localFlag("photoEdition2"))
        prior.state["letterEdition1"] = nil
        prior.state["posts"] = prior.rows("posts").filter { ![119,120,122].contains($0.localID()) }
        prior.state["comments"] = prior.rows("comments").filter { ![119,120,122].contains($0.localID("postId")) }
        prior.change("posts",id:121) { $0["content"] = "保留这封信的修改" }
        prior.change("trialEvents",id:701) { $0["coverUrl"] = nil }
        try prior.save()

        let restored = TrialCampus(directory:dir)
        XCTAssertEqual(restored.who,7)
        XCTAssertTrue(restored.state.localFlag("letterEdition1"))
        XCTAssertNil(restored.visiblePost(119))
        XCTAssertNil(restored.trFind("trialEvents",701)?["coverUrl"])
        XCTAssertEqual(restored.visiblePost(121)?.localText("content"),"保留这封信的修改")
        for id: Int64 in 120...122 {
            XCTAssertEqual(restored.rows("posts").filter { $0.localID() == id }.count,1)
            XCTAssertEqual(restored.visibleComments(id).count,1)
        }
        restored.state["posts"] = restored.rows("posts").filter { $0.localID() != 120 }
        try restored.save()
        let again = TrialCampus(directory:dir)
        XCTAssertNil(again.visiblePost(120))
        XCTAssertEqual(again.visibleComments(122).count,1)
    }

    func testUpgradeKeepsLocalEditsDeletedRowsAndCustomCovers() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = TrialCampus(directory:dir)
        _ = try old.activate(7)
        old.state["photoEdition2"] = nil
        old.state["letterEdition1"] = nil
        old.state["posts"] = old.rows("posts").filter { $0.localID() <= 112 }
        old.state["comments"] = old.rows("comments").filter { $0.localID("postId") <= 111 }
        old.change("posts",id:111) {
            $0["editedAt"] = old.iso()
            $0["content"] = "手动改过的 PO"
            $0["images"] = ["sample:orange","sample:grey","sample:kitten"]
        }
        old.change("posts",id:112) { $0["status"] = "deleted" }
        old.change("trialEvents",id:701) { $0["version"] = 2; $0["coverUrl"] = nil }
        old.change("trialEvents",id:702) { $0["coverUrl"] = "sample:myphoto" }
        old.state["seen:7"] = ["P:109"]
        try old.save()
        let restored = TrialCampus(directory:dir)
        XCTAssertEqual(restored.who,7)
        XCTAssertEqual(restored.state["seen:7"] as? [String],["P:109"])
        XCTAssertNil(restored.visiblePost(112))
        XCTAssertEqual(restored.visiblePost(111)?.localText("content"),"手动改过的 PO")
        XCTAssertEqual((restored.visiblePost(111)?["images"] as? [String])?.first,"sample:orange")
        XCTAssertNil(restored.trFind("trialEvents",701)?["coverUrl"])
        XCTAssertEqual(restored.trFind("trialEvents",702)?.localText("coverUrl"),"sample:myphoto")
        let second = TrialCampus(directory:dir)
        XCTAssertEqual(second.rows("posts").filter { $0.localID() == 119 }.count,1)
        for id: Int64 in 120...122 {
            XCTAssertEqual(second.rows("posts").filter { $0.localID() == id }.count,1)
            XCTAssertEqual(second.visibleComments(id).count,1)
        }
        XCTAssertEqual(second.visibleComments(119).count,2)
        XCTAssertEqual(second.rows("comments").count,restored.rows("comments").count)
    }

    func testFreshInstallAndIdentityPermissionsUseRealResponseModels() throws {
        let c = TrialCampus(directory:nil)
        let first = try c.activate()
        XCTAssertEqual(first.user.nickname,"zzy")
        XCTAssertTrue(first.user.onboardingCompleted == true)
        let roster = c.roster()
        XCTAssertEqual(Set(roster.map(\.id)),Set(Array(Int64(1)...18) + [99]))
        XCTAssertEqual(Set(roster.map(\.uid)).count,19)
        XCTAssertEqual(roster.first(where:{$0.id == 4})?.photo,"sample:uni")
        XCTAssertEqual(roster.first(where:{$0.id == 99})?.photo,"sample:bud")
        XCTAssertEqual(roster.first(where:{$0.id == 99})?.name,"新同学")
        XCTAssertEqual(roster.first(where:{$0.id == 1})?.desk,"")
        XCTAssertEqual(roster.first(where:{$0.id == 6})?.desk,"社团工作台")
        XCTAssertEqual(roster.first(where:{$0.id == 9})?.desk,"表白墙工作台")
        for entry in roster {
            if entry.id != 4 && entry.id != 99 {
                XCTAssertEqual(entry.photo,"sample:pfp\(entry.id)")
                XCTAssertGreaterThan(try TrialMedia.scene("pfp\(entry.id)").0.count,100)
            }
            if (12...18).contains(entry.id) {
                XCTAssertFalse(entry.active)
                XCTAssertEqual(entry.invitations,0)
            }
            let auth = try c.activate(entry.id)
            let me: UserProfile = try c.perform(.init("users/me"),token:auth.token)
            XCTAssertEqual(me.id,entry.id)
            let page: CampusStreamPage = try c.perform(.init("posts/stream"),token:auth.token)
            XCTAssertFalse(page.items.isEmpty)
            let permissions: Capabilities = try c.perform(.init("users/me/capabilities"),token:auth.token)
            XCTAssertEqual(permissions.hasDesk,entry.active)
            let posts:PostPage = try c.perform(.init("posts/site"),token:auth.token)
            XCTAssertTrue(posts.items.contains(where:{$0.id == 111}))
        }
    }

    func testStudentNamesFollowTheCurrentPublicProfileAcrossPostsRoomsAndMessages() throws {
        let campus = TrialCampus(directory:nil)
        let student = try campus.activate(2)
        let _: UserProfile = try campus.perform(.init("users/me","PUT",[],
            ["nickname":"换了个名字","avatarUrl":"sample:lake"]),token:student.token)
        let viewer = try campus.activate(1)
        let feed: PostPage = try campus.perform(.init("posts/site"),token:viewer.token)
        XCTAssertEqual(Array(feed.items.prefix(4).map(\.id)),[111,123,110,119])
        let first = try XCTUnwrap(feed.items.first)
        XCTAssertEqual(first.title,"图二你下来")
        XCTAssertEqual(first.author.nickname,"换了个名字")
        XCTAssertEqual(first.author.avatarUrl,"sample:lake")
        let main: PostCommentPage = try campus.perform(.init("posts/111/comments/page"),token:viewer.token)
        let root = try XCTUnwrap(main.items.first)
        XCTAssertEqual(root.comment.author.nickname,"🍊")
        XCTAssertEqual(root.childCount,2)
        let replies: PostCommentPage = try campus.perform(.init("posts/111/comments/page","GET",
            [URLQueryItem(name:"rootId",value:String(root.id))]),token:viewer.token)
        XCTAssertEqual(replies.items.map(\.id),[202,203])
        XCTAssertEqual(replies.items.first?.comment.author.avatarUrl,"sample:lake")
        XCTAssertEqual(replies.items.last?.replyToName,"换了个名字")
        let group: RoomDetail = try campus.perform(.init("groups/861"),token:viewer.token)
        XCTAssertEqual(group.notice?.author,"换了个名字")
        let line: RoomLine = try campus.perform(.init("groups/861/messages/877"),token:viewer.token)
        XCTAssertEqual(line.author.nickname,"换了个名字")
        XCTAssertEqual(line.author.avatarUrl,"sample:lake")
        XCTAssertEqual(line.visibleReply?.author,"zzy")
        let chat: ConversationView = try campus.perform(.init("messages/conversations/881"),token:viewer.token)
        XCTAssertEqual(chat.peer.nickname,"换了个名字")
        XCTAssertEqual(chat.peer.avatarUrl,"sample:lake")
        let notifications: AppNotificationPage = try campus.perform(.init("notifications"),token:viewer.token)
        XCTAssertEqual(notifications.items.first(where:{$0.id == 894})?.title,"换了个名字 咨询了你的闲置")
        let _: [String:Bool] = try campus.perform(.init("users/QY102/block","POST"),token:viewer.token)
        let restricted: AppNotificationPage = try campus.perform(.init("notifications"),token:viewer.token)
        XCTAssertEqual(restricted.items.first(where:{$0.id == 894})?.title,"有人咨询了你的闲置")
    }

    func testSavedPostsAndSwitchingBackRejectStaleRequests() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let c = TrialCampus(directory:dir)
        let a = try c.activate(1)
        let baseline:[PostView] = try c.perform(.init("users/me/post-favorites"),token:a.token)
        XCTAssertFalse(baseline.contains(where:{$0.id == 111}))
        let saved: Bool = try c.perform(.init("posts/111/favorite","POST"),token:a.token)
        XCTAssertTrue(saved)
        let new:PostView = try c.perform(.init("posts","POST",[],["content":"想借一本算法书","tags":["求助"]]),token:a.token)
        let b = try c.activate(9)
        let view: PostView = try c.perform(.init("posts/111"),token:b.token)
        XCTAssertEqual(view.favorited,false)
        let title:PostView = try c.perform(.init("posts/\(new.id)"),token:b.token)
        XCTAssertEqual(title.content,"想借一本算法书")
        let newer = try c.activate(1)
        XCTAssertThrowsError(try c.perform(.init("posts/111/favorite","DELETE"),token:a.token,as:Bool.self))
        XCTAssertThrowsError(try c.perform(.init("users/me"),token:b.token,as:UserProfile.self))
        XCTAssertThrowsError(try c.activate(-1))
        XCTAssertNoThrow(try c.perform(.init("users/me"),token:newer.token,as:UserProfile.self))
        let restored = TrialCampus(directory:dir)
        let session = try restored.activate()
        let favorites:[PostView] = try restored.perform(.init("users/me/post-favorites"),token:session.token)
        XCTAssertEqual(favorites.map(\.id),[111] + baseline.map(\.id))
        XCTAssertEqual(session.user.id,1)
        XCTAssertFalse(try String(contentsOf:dir.appendingPathComponent("campus.json"),encoding:.utf8).contains("qinglan.personal."))
    }

    func testLocalMediaAndPrivateRouteBoundaries() throws {
        let c = TrialCampus(directory:nil)
        let user = try c.activate()
        let key = try XCTUnwrap(TrialMedia.sampleURL("orange"))
        XCTAssertEqual(try c.download(key,token:nil).1,"image/webp")
        XCTAssertNil(TrialMedia.sampleURL("../campus"))
        XCTAssertThrowsError(try c.download(URL(string:"https://other.school.cn/api/v1/sample/orange")!,token:user.token))
        let bad = TrialRequest("media/upload","POST",[],["data":Data("not a photo".utf8)])
        XCTAssertThrowsError(try c.perform(bad,token:user.token,as:UploadResponse.self))
        let url = TrialEnvironment.localURL.appendingPathComponent("media/506/content")
        _ = try c.activate(9)
        XCTAssertThrowsError(try c.download(url,token:user.token))
    }

    func testRequiresExplicitSchoolEndpointAndLocalCredentialsNeverLeave() throws {
        for bad in ["","http://test.school.cn","https://127.0.0.1","https://example.com",
                    "https://student@test.school.cn","https://test.school.cn/other","https://test.school.cn?x=1",
                    "https://test.school.cn:8888","https://test.school.cn/../api/v1",
                    TrialEnvironment.localURL.absoluteString] {
            XCTAssertNil(TrialEnvironment.schoolURL(bad),bad)
        }
        let target = try XCTUnwrap(TrialEnvironment.schoolURL("https://campus.school.cn/"))
        XCTAssertEqual(target.absoluteString,"https://campus.school.cn/api/v1")
        XCTAssertEqual(TrialEnvironment.schoolURL(target.absoluteString),target)
        XCTAssertThrowsError(try TrialEnvironment.guardNetwork(target.appendingPathComponent("users/me"),token:"qinglan.personal.test"))
        XCTAssertThrowsError(try TrialEnvironment.guardNetwork(TrialEnvironment.localURL.appendingPathComponent("posts"),token:nil))
    }
}
