import Foundation
import XCTest
@testable import UniPOCore

final class TrialPublicationTests: XCTestCase {
    private let campus = TrialCampus(directory:nil)
    private var token = ""
    private func select(_ id:Int64) throws { token = try campus.activate(id).token }

    private func get<T:Decodable>(_ path:String, _ method:String = "GET", _ body:TrialRow = [:],
                                  query:[String:String] = [:], key:String? = nil, as type:T.Type = T.self) throws -> T {
        let q = query.map { URLQueryItem(name:$0.key,value:$0.value) }
        return try campus.perform(.init(path,method,q,body,submissionKey:key),token:token,as:type)
    }

    private struct Outcome:Decodable { let state:String }

    func testAnonymousAuthorHiddenInReviewAndCommentsIncludingRetries() throws {
        try select(1)
        let form: TrialRow = [
            "title":"谢谢图书馆门前递伞的你","content":"伞在门卫处。","board":"school",
            "tags":["表白墙","感谢"],"anonymous":true,"images":[String](),
            "destination":["schoolId":1,"scopeId":1]
        ]
        let path = "posts/letters/anonymous"
        let original = campus.person(1).localID("xp")
        XCTAssertThrowsError(try get(path,"POST",form.merging(["images":["/api/media/1/content"]]) { _,n in n },as:PostView.self))
        XCTAssertThrowsError(try get(path,"POST",form.merging(["tags":["日常"]]) { _,n in n },as:PostView.self))
        let posted:PostView = try get(path,"POST",form,key:"letter-key")
        XCTAssertEqual(posted.status,"pending")
        XCTAssertEqual(posted.author.id,1)
        XCTAssertEqual(posted.anonymous,true)
        let replay:PostView = try get(path,"POST",form,key:"letter-key")
        XCTAssertEqual(posted.id,replay.id)
        XCTAssertEqual(campus.person(1).localID("xp"),original+12)
        XCTAssertThrowsError(try get(path,"POST",form.merging(["content":"另一篇"]) { _,n in n },key:"letter-key",as:PostView.self))
        try select(9)
        let postPath = "posts/\(posted.id)"
        XCTAssertThrowsError(try get(postPath,as:PostView.self))
        let waiting:DeskBatch = try get("governance/letters")
        let envelope = try XCTUnwrap(waiting.items.first)
        let action = "governance/letters/\(envelope.id)"
        let _:Outcome = try get(action,"PUT",["version":envelope.version,"action":"CLAIM"])
        let query = [URLQueryItem(name:"mode",value:"held")]
        let raw = try XCTUnwrap(try campus.duties(.init("governance/letters","GET",query)) as? TrialRow)
        let rows = try XCTUnwrap(raw["items"] as? [TrialRow])
        let held = try XCTUnwrap(rows.first { $0.localID() == envelope.id })
        XCTAssertEqual(held.localText("title"),posted.title)
        XCTAssertTrue(Set(held.keys).isDisjoint(with:["author","authorId","account","uid","avatarUrl","nickname","studentId","targetId"]))
        let approved:Outcome = try get(action,"PUT",["version":held.localID("version"),"action":"APPROVE"])
        XCTAssertEqual(approved.state,"APPROVED")
        let peer:PostView = try get(postPath)
        XCTAssertEqual(peer.author.id,0)
        XCTAssertEqual(peer.author.uid,"00000000")
        XCTAssertNil(peer.author.avatarUrl)
        XCTAssertNil(peer.author.major)
        let before:PublicUserProfile = try get("users/QY101")
        try select(1)
        let _:Bool = try get(postPath+"/like","POST")
        let _:Bool = try get(postPath+"/favorite","POST")
        for route in ["users/me/likes","users/QY101/post-favorites"] {
            let own:[PostView] = try get(route)
            XCTAssertTrue(own.contains { $0.id == posted.id })
        }
        let reply:CommentView = try get(postPath+"/comments","POST",["content":"已经归还。"],key:"comment-key")
        let retry:CommentView = try get(postPath+"/comments","POST",["content":"已经归还。"],key:"comment-key")
        XCTAssertEqual(reply.id,retry.id)
        XCTAssertThrowsError(try get(postPath+"/comments","POST",["content":"谢谢"],key:"comment-key",as:CommentView.self))
        XCTAssertEqual(campus.person(1).localID("xp"),original+16)
        try select(2)
        let comments:[CommentView] = try get(postPath+"/comments")
        XCTAssertEqual(comments.count,1)
        XCTAssertEqual(comments.first?.author.uid,"00000000")
        let after:PublicUserProfile = try get("users/QY101")
        XCTAssertEqual(before.stats.comments,after.stats.comments)
        XCTAssertEqual(before.stats.favorites,after.stats.favorites)
        XCTAssertEqual(before.stats.likedPosts,after.stats.likedPosts)
        for route in ["posts","likes","post-favorites"] {
            let student:[PostView] = try get("users/QY101/"+route)
            XCTAssertFalse(student.contains { $0.id == posted.id })
        }
    }

    func testLetterPhotoRequiresCurrentLeaseAndIsNeverPublicOrReusable() throws {
        try select(1)
        let bytes = Data([255,216,255,226,0,2,255,217])
        let stored = try campus.uploadPhoto(TrialRequest("media/upload","POST",[URLQueryItem(name:"purpose",value:"letter_photo")],["data":bytes]))
        let path = stored.localText("url")
        let image = try XCTUnwrap(URL(string:path, relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        XCTAssertThrowsError(try campus.download(image,token:nil))
        XCTAssertEqual(try campus.download(image,token:token).0,bytes)
        let form:TrialRow = ["title":"借过一束阳光","content":"图书馆窗边见","tags":["表白墙","感谢"],
                            "anonymous":true,"board":"school","images":[path]]
        let post:PostView = try get("posts/letters/anonymous","POST",form)
        XCTAssertThrowsError(try get("posts/letters/anonymous","POST",form,as:PostView.self))
        XCTAssertThrowsError(try get("posts","POST",["tags":["日常"],"images":[path],"content":"今天"],as:PostView.self))
        try select(2)
        XCTAssertThrowsError(try campus.download(image,token:token))
        try select(9)
        XCTAssertThrowsError(try campus.download(image,token:token))
        let inbox:DeskBatch = try get("governance/letters")
        let fresh = try XCTUnwrap(inbox.items.first)
        let action = "governance/letters/\(fresh.id)"
        let _:Outcome = try get(action,"PUT",["action":"CLAIM","version":fresh.version])
        XCTAssertEqual(try campus.download(image,token:token).0,bytes)
        let held:DeskBatch = try get("governance/letters",query:["mode":"held"])
        let version = try XCTUnwrap(held.items.first?.version)
        let _:Outcome = try get(action,"PUT",["action":"RELEASE","version":version])
        XCTAssertThrowsError(try campus.download(image,token:token))
        let again:DeskBatch = try get("governance/letters")
        let waiting = try XCTUnwrap(again.items.first { $0.id == fresh.id })
        let _:Outcome = try get(action,"PUT",["action":"CLAIM","version":waiting.version])
        let newLease:DeskBatch = try get("governance/letters",query:["mode":"held"])
        let current = try XCTUnwrap(newLease.items.first { $0.id == fresh.id })
        let _:Outcome = try get(action,"PUT",["action":"ESCALATE","version":current.version])
        XCTAssertThrowsError(try campus.download(image,token:token))
        try select(4)
        let ticket = try XCTUnwrap(campus.rows("trialCases").first { $0.tdInt("letterId") == fresh.id })
        XCTAssertNotNil(campus.trialReviewPost(ticket))
        XCTAssertNil(campus.trialReviewPost(ticket.tdPlus(["status":"RESOLVED"])))
        XCTAssertNil(campus.trialReviewPost(ticket.tdPlus(["letterId":0])))
        XCTAssertEqual(try campus.download(image,token:token).0,bytes)
        let taken = ticket.tdPlus(["status":"IN_PROGRESS","assignee":5])
        campus.tdSave("trialCases",taken)
        XCTAssertNil(campus.trialReviewPost(taken))
        XCTAssertThrowsError(try campus.download(image,token:token))
        try select(1)
        XCTAssertEqual(try campus.download(image,token:token).0,bytes)
        let _:Bool = try get("posts/\(post.id)","DELETE")
        XCTAssertThrowsError(try campus.download(image,token:token))
    }

    func testCompletedLostItemDropsFromRecommendationsButKeepsQuoteAndImage() throws {
        try select(1)
        let title = "谁的钥匙落在食堂了"
        let text = String(repeating:"蓝色钥匙扣，交到食堂值班处。",count:14)
        let photo = "sample:books"
        let wall:TrialRow = ["kind":"FOUND","category":title,"place":"食堂","moment":campus.iso(-60)]
        let form:TrialRow = ["title":title,"content":text,"tags":["失物招领"],"wall":wall,"images":[photo]]
        let post:PostView = try get("posts","POST",form)
        let url = try XCTUnwrap(CampusLink.post(post.id).attachmentURL)
        let reference:PostView = try get("posts","POST",["tags":["日常"],"content":"同学们帮忙看看。","attachmentUrl":url])
        XCTAssertEqual(reference.attachment?.title,title)
        XCTAssertEqual(reference.attachment?.images,[photo])
        XCTAssertEqual(reference.attachment?.excerpt,text)
        let path = "wall/\(post.id)"
        let change:TrialRow = ["version":try XCTUnwrap(post.wall?.version),"action":"CLOSE"]
        try select(2)
        XCTAssertThrowsError(try get(path,"PUT",change,as:WallCard.self))
        let open:CampusStreamPage = try get("posts/stream")
        XCTAssertTrue(open.items.contains { $0.post?.id == post.id })
        try select(1)
        let closed:WallCard = try get(path,"PUT",change)
        XCTAssertEqual(closed.label(),"已领取")
        XCTAssertThrowsError(try get(path,"PUT",change,as:WallCard.self))
        try select(2)
        let stream:CampusStreamPage = try get("posts/stream")
        XCTAssertFalse(stream.items.contains { $0.post?.id == post.id })
        let reread:PostView = try get("posts/\(reference.id)")
        XCTAssertEqual(reread.attachment?.wall?.label(),"已领取")
        XCTAssertEqual(reread.attachment?.images,[photo])
        XCTAssertEqual(reread.attachment?.excerpt,text)
        XCTAssertEqual(reread.attachment?.title,title)
        let closedDetail:PostView = try get("posts/\(post.id)")
        XCTAssertEqual(closedDetail.images,[photo])
    }

    func testPollAudienceAppliesToListsChildrenVotingAndTransfers() throws {
        try select(1)
        var draft = CampusDraft(kind:.poll)
        draft.title = "专业展映周选哪天？"
        draft.options = ["周六","周日"]
        draft.endsAt = campus.iso(86400)
        draft.imageId = 12
        try draft.address(.major,target:1)
        XCTAssertNil(draft.imageId)
        var payload = try draft.payload()
        payload["expectedSchoolId"] = 1
        let base = "campus/entries"
        let create = base+"/scoped-poll"
        XCTAssertThrowsError(try get(base,"POST",payload,as:CampusItem.self))
        XCTAssertThrowsError(try get(create,"POST",payload.merging(["scopeId":2]){ _,n in n },as:CampusItem.self))
        let entry:CampusItem = try get(create,"POST",payload)
        XCTAssertEqual(entry.audience,.major)
        let path = base+"/\(entry.id)"
        let q = ["kind":"ENTRY","parentId":"\(entry.id)"]
        try select(4)
        let approved:CampusItem = try get(path+"/review","POST",["action":"APPROVE","reason":"核实通过"])
        XCTAssertTrue(approved.live)
        try select(3)
        let choices:CampusPage = try get(base,query:q)
        XCTAssertEqual(choices.items.count,2)
        let first = try XCTUnwrap(choices.items.first)
        XCTAssertEqual(first.scopeId,1)
        let choicePath = base+"/\(first.id)"
        let voted:CampusItem = try get(choicePath+"/vote","POST")
        XCTAssertTrue(voted.voted)
        let _:UserProfile = try get("users/me","PUT",["collegeId":2,"majorId":2])
        XCTAssertThrowsError(try get(path,as:CampusItem.self))
        XCTAssertThrowsError(try get(base,query:q,as:CampusPage.self))
        try select(2)
        XCTAssertThrowsError(try get(choicePath,as:CampusItem.self))
        XCTAssertThrowsError(try get(choicePath+"/vote","POST",as:CampusItem.self))
        let unseen:CampusPage = try get(base,query:["kind":"POLL"])
        XCTAssertFalse(unseen.items.contains { $0.id == entry.id })
    }
}
