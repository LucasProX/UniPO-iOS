import XCTest
@testable import UniPOCore

final class CampusLifeTests: XCTestCase {
    func testPreviewOnlyOpensForCompleteSingleChoicePoll() {
        var draft = CampusDraft(kind:.poll)
        let start = Date(timeIntervalSince1970:1_700_000_000)
        let later = start.addingTimeInterval(10)
        func hint(_ choices:[String]) -> String? { draft.previewIssue(choices:choices,deadline:later,now:start) }
        XCTAssertTrue(hint(["",""])?.contains("题目") == true)
        draft.title = "去哪里玩？"
        XCTAssertTrue(hint([" ",""])?.contains("2") == true)
        XCTAssertTrue(hint(["操场",""])?.contains("1") == true)
        XCTAssertTrue(hint(["操场"," 操场 "])?.contains("重复") == true)
        XCTAssertNotNil(hint(["操场","书店",""]))
        XCTAssertNil(hint(["操场","书店"]))
        XCTAssertNotNil(draft.previewIssue(choices:["操场","书店"],deadline:start,now:start))
        draft.category = "征集"
        XCTAssertNil(hint([]))
    }

    private func ballot(_ options:[[String:Any]]? = nil, closed:Bool = false, total:Int = 0,
                        category:String = "投票", status:String = "LIVE") throws -> CampusItem {
        var fields: [String:Any] = [
            "id":7, "kind":"POLL", "title":"去哪里写生", "category":category, "body":"", "status":status,
            "points":total, "samples":0, "mine":false, "voted":false, "closed":closed, "flagged":false,
            "reasons":[], "submittedAt":"2026-12-29T00:00:00+08:00", "endsAt":"2026-12-31T00:00:00+08:00"
        ]
        fields["choicePreview"] = options
        return try JSONDecoder().decode(CampusItem.self,from:JSONSerialization.data(withJSONObject:fields))
    }

    func testOpenBallotTeaserShowsTwoInCreationOrderAndNeverPoints() throws {
        let options:[[String:Any]] = [
            ["id":81, "title":"湖边", "points":87], ["id":14,"title":"山顶", "points":NSNull()],
            ["id":15,"title":"栈桥"], ["id":19,"title":"亭子"]
        ]
        let poll = try ballot(options)
        XCTAssertEqual(poll.teaser,.options(titles:["山顶","栈桥"],more:2))
        XCTAssertEqual(poll.ballotPhase(at: .distantFuture),.verifying)
        XCTAssertNil(try ballot().teaser)
        XCTAssertNil(try ballot(options,status:"PENDING").teaser)
        XCTAssertNil(try ballot(options,category:"摄影").teaser)
        XCTAssertNil(try ballot(options + [options[0]]).teaser)
        XCTAssertNil(try ballot([["id":0,"title":"无效"]]).teaser)
        XCTAssertNil(try ballot([["id":4,"title":"  "]]).teaser)
    }

    func testFixedPollHidesScoresAndResultSharingUntilVotingOrClosure() throws {
        let poll = try ballot(total:8)
        let fields:[String:Any] = [
            "id":8,"parentId":7,"kind":"ENTRY","title":"湖边","category":"作品","body":"","status":"LIVE",
            "points":8,"samples":0,"mine":false,"voted":false,"closed":false,"flagged":false,"reasons":[],
            "submittedAt":"2026-12-29T00:00:00+08:00"
        ]
        let option = try JSONDecoder().decode(CampusItem.self,from:JSONSerialization.data(withJSONObject:fields))
        XCTAssertFalse(poll.showsChoiceTotals)
        XCTAssertNil(CampusStanding.summary(for:poll,choices:[option],at:.distantPast))
        XCTAssertTrue(try ballot(closed:true,total:8).showsChoiceTotals)
        XCTAssertTrue(try ballot(total:8,category:"摄影").showsChoiceTotals)
        XCTAssertFalse(try ballot(closed:true,status:"PENDING").showsChoiceTotals)
        XCTAssertNotNil(CampusStanding.summary(for:try ballot(closed:true,total:8),choices:[option],at:.distantFuture))
    }

    func testClosedPreviewsRequireConfirmedPositiveVotesAndStableTies() throws {
        let options:[[String:Any]] = [
            ["id":81,"title":"山顶","points":6],["id":14,"title":"湖边","points":6],
            ["id":38,"title":"栈桥","points":1]
        ]
        XCTAssertEqual(try ballot(options,closed:true,total:13).teaser,.winner(title:"湖边",points:6,tiedCount:2))
        XCTAssertEqual(try ballot(Array(options.dropFirst()),closed:true,total:7).teaser,.winner(title:"湖边",points:6,tiedCount:1))
        XCTAssertEqual(try ballot([["id":9,"title":"桥","points":0]],closed:true).teaser,.noVotes)
        XCTAssertNil(try ballot(options + [["id":90,"title":"河畔"]],closed:true,total:13).teaser)
        XCTAssertNil(try ballot(options + [["id":90,"title":"河畔","points":-1]],closed:true,total:13).teaser)
        XCTAssertNil(try ballot(options,closed:true,total:0).teaser)
    }

    func testCampusSearchCountsScalarsAndConcealsTheTerm() {
        let text = String(repeating:"🦢",count:60)
        let q = CampusQuery(" \n" + text + "\t ")
        XCTAssertEqual(q,CampusQuery(text))
        XCTAssertNil(q.problem)
        XCTAssertNotNil(CampusQuery(text + "来").problem)
        XCTAssertNotNil(CampusQuery("自习\n馆").problem)
        XCTAssertNotNil(CampusQuery("美\u{85}术").problem)
        XCTAssertFalse(String(reflecting:q).contains("🦢"))
        XCTAssertFalse(String(describing:q).contains("🦢"))
    }

    func testReturningToBoardRefetchesDepthThroughShortPagesWithFreshCursors() async throws {
        let poll = try ballot()
        let hidden = try ballot(status:"REMOVED")
        var visited = [String?]()
        let pages = try await CampusBoardPages.reload(kind:.poll,scope:"",depth:4) { cursor in
            visited.append(cursor)
            switch cursor {
            case nil: return CampusPage(items:[hidden],nextCursor:"fresh",hasMore:true,limit:20,canReview:false)
            case "fresh": return CampusPage(items:[poll],nextCursor:"last",hasMore:true,limit:20,canReview:false)
            default: return CampusPage(items:[poll],nextCursor:nil,hasMore:false,limit:20,canReview:true)
            }
        }
        XCTAssertEqual(visited,[nil,"fresh","last"])
        XCTAssertEqual(pages.depth,3)
        XCTAssertEqual(pages.items.map(\.id),[7])
        XCTAssertNil(pages.cursor)
        XCTAssertTrue(pages.canReview)
    }

    func testBoardRejectsCursorCyclesAndClearsTheReviewQueueAfterLossOfAccess() throws {
        let poll = try ballot()
        var pages = CampusBoardPages()
        func page(_ next:String?,_ allowed:Bool = true) -> CampusPage {
            CampusPage(items:[poll],nextCursor:next,hasMore:next != nil,limit:20,canReview:allowed)
        }
        try pages.append(page("A"),kind:.poll,scope:"queue")
        try pages.append(page("B"),kind:.poll,scope:"queue")
        XCTAssertThrowsError(try pages.append(page("A"),kind:.poll,scope:"queue"))
        XCTAssertEqual(pages.items.count,1)
        XCTAssertEqual(pages.cursor,"B")
        XCTAssertThrowsError(try pages.append(page(nil,false),kind:.poll,scope:"queue"))
        XCTAssertTrue(pages.items.isEmpty)
        XCTAssertFalse(pages.canReview)
        XCTAssertNil(pages.cursor)
        XCTAssertEqual(pages.depth,0)
    }

    func testNoCoordinatesOrDiningFieldsInCatSubmission() throws {
        var draft = CampusDraft(kind: .cat)
        draft.title = " 小白 "
        draft.body = "第一次见到它"
        draft.latitude = 31.1234
        draft.longitude = 120.1234
        draft.priceCents = 800
        let json = try draft.payload()
        XCTAssertNil(json["latitude"])
        XCTAssertNil(json["longitude"])
        XCTAssertNil(json["priceCents"])
        XCTAssertEqual(json["title"] as? String, "小白")
        XCTAssertEqual(json["kind"] as? String, "CAT")
    }

    func testQuestionOnlyUsesDistinctOptionsAndKeepsDescriptionOptional() throws {
        var poll = CampusDraft(kind:.poll)
        poll.title = "去哪里？"
        poll.options = [" 公园 ","博物馆"]
        poll.endsAt = "2027-03-01T00:00:00+08:00"
        let json = try poll.payload()
        XCTAssertEqual(json["body"] as? String,CampusDraft.pollNote)
        XCTAssertEqual(json["options"] as? [String],["公园","博物馆"])
        poll.options = ["公园"," 公园"]
        XCTAssertThrowsError(try poll.payload())
        poll.options = ["公园","  "]
        XCTAssertThrowsError(try poll.payload())
        XCTAssertFalse(CampusDraft.validChoices(["一"]))
        XCTAssertFalse(CampusDraft.validChoices((1...9).map(String.init)))
        poll.category = "摄影"
        poll.options = []
        XCTAssertEqual(try poll.payload()["body"] as? String,"")
    }

    func testTiedResultsIncludeOnlyVisibleChoicesOfThisBallot() throws {
        func option(_ id:Int,_ points:Int,_ status:String = "LIVE",_ parent:Int = 7) throws -> CampusItem {
            let fields:[String:Any] = ["id":id,"kind":"ENTRY","parentId":parent,"category":"作品","title":"条目\(id)","body":"",
                "status":status,"points":points,"samples":0,"mine":false,"voted":false,"closed":true,
                "flagged":false,"reasons":[],"submittedAt":"2026-12-01T00:00:00+08:00"]
            return try JSONDecoder().decode(CampusItem.self,from:JSONSerialization.data(withJSONObject:fields))
        }
        let rows = try [option(3,1),option(2,4),option(1,4),option(4,0),option(5,11,"REMOVED"),option(6,9,"LIVE",8),option(3,1)]
        let results = CampusStanding.results(ballot:7,choices:rows)
        XCTAssertEqual(results.map(\.id),[1,2,3,4])
        XCTAssertEqual(results.map(\.rank),[1,1,3,nil])
        XCTAssertEqual(results.filter(\.medal).count,3)
        XCTAssertTrue(results[0].tied && results[1].tied)
        XCTAssertFalse(results[3].tied)
        XCTAssertTrue(CampusStanding.results(ballot:7,choices:[]).isEmpty)
    }

    func testSharedPollUsesOnlyTheVisibleOrderedChoicesAndConfirmedPhase() throws {
        let end = "2026-12-01T08:00:00+08:00"
        let deadline = try XCTUnwrap(BulletinDraft.parse(end))
        func item(_ id:Int, _ title:String, _ count:Int, parent:Int? = nil,
                  status:String = "LIVE", closed:Bool = true) throws -> CampusItem {
            var fields:[String:Any] = [
                "id":id, "kind":parent == nil ? "POLL" : "ENTRY", "category":"投票",
                "title":title, "body":"", "endsAt":end, "status":status, "points":count,
                "samples":0, "mine":true, "voted":true, "closed":closed, "flagged":false,
                "reasons":[], "submittedAt":"2026-11-29T08:00:00+08:00"
            ]
            fields["parentId"] = parent
            return try JSONDecoder().decode(CampusItem.self, from:JSONSerialization.data(withJSONObject:fields))
        }
        let choices = try [item(3,"西湖",1,parent:7), item(4,"江边",3,parent:7), item(9,"外校",90,parent:88),
                           item(2,"树林",3,parent:7), item(8,"已撤回",8,parent:7,status:"REMOVED"),
                           item(3,"西湖",1,parent:7)]
        let poll = try item(7,"去哪写生",7)
        let summary = try XCTUnwrap(CampusStanding.summary(for:poll,choices:choices,at:deadline))
        XCTAssertEqual(summary.components(separatedBy:"\n"),[
            "UniPO · 去哪写生", "最终结果 · 共 7 票 · 可见前 3 项",
            "并列第 1 名 · 树林 · 3 票", "并列第 1 名 · 江边 · 3 票", "第 3 名 · 西湖 · 1 票"
        ])
        let stale = try item(7,"去哪写生",7,closed:false)
        XCTAssertEqual(stale.displayedChildren(choices).map(\.id),[2,3,4])
        XCTAssertEqual(try ballot(category:"摄影").displayedChildren(choices).map(\.id),choices.map(\.id))
        XCTAssertNil(CampusStanding.summary(for:stale,choices:choices,at:deadline))
        let current = try XCTUnwrap(CampusStanding.summary(for:stale,choices:choices,at:deadline.addingTimeInterval(-1)))
        XCTAssertEqual(current.components(separatedBy:"\n"),[
            "UniPO · 去哪写生","当前票数 · 共 7 票","树林 · 3 票","西湖 · 1 票","江边 · 3 票"
        ])
        XCTAssertNil(CampusStanding.summary(for:poll,choices:[],at:deadline))
        XCTAssertNil(CampusStanding.summary(for:try item(7,"未通过",7,status:"REJECTED"),choices:choices,at:deadline))
    }

    func testCentsAreExact() {
        XCTAssertEqual(CampusDraft.price("9.90"), 990)
        XCTAssertEqual(CampusDraft.price(" 10 "), 1000)
        XCTAssertNil(CampusDraft.price("1.199"))
        XCTAssertNil(CampusDraft.price("0"))
        XCTAssertNil(CampusDraft.price("1e2"))
    }

    func testReportOnlyExportsSelectedFields() {
        let year = CampusYear(year: 2026, attended: 3, mutual: 1, completed: 0, stories: 2, badges: 0, replies: 4)
        XCTAssertEqual(year.selected([]), [])
        XCTAssertEqual(year.selected([.replies, .stories]), [.stories, .replies])
        XCTAssertEqual(year.count(.replies), 4)
    }

    func testPollDeadlineAndPermissionComeFromServer() throws {
        let data = Data(#"""
        {"items":[{"id":4,"kind":"POLL","category":"摄影","title":"光影","body":"发作品",
          "status":"LIVE","points":0,"samples":0,"mine":false,"voted":false,"closed":true,
          "flagged":false,"reasons":[],"submittedAt":"2026-12-01T00:00:00+08:00"}],
          "hasMore":false,"limit":20,"canReview":false}
        """#.utf8)
        let page = try JSONDecoder().decode(CampusPage.self, from: data)
        XCTAssertFalse(page.canReview)
        XCTAssertFalse(try XCTUnwrap(page.items.first).acceptsChildren)
        XCTAssertEqual(page.items.first?.statusText, "已截止")
    }

    func testBallotStateClosesBeforeServerConfirmationAndNeverReenablesAWithdrawnVote() throws {
        let end = "2026-12-30T18:00:00+08:00"
        let time = try XCTUnwrap(BulletinDraft.parse(end))
        let before = time.addingTimeInterval(-1)
        func item(parent:Int? = nil, status:String = "LIVE", voted:Bool = false, closed:Bool = false) throws -> CampusItem {
            var input: [String:Any] = ["id":parent == nil ? 21 : 32, "kind":parent == nil ? "POLL" : "ENTRY",
                "title":"UniPO 湖边合影","body":CampusDraft.pollNote,"category":"投票","status":status,
                "points":0,"samples":0,"mine":false,"voted":voted,"closed":closed,"flagged":false,
                "reasons":[],"submittedAt":end,"endsAt":end]
            input["parentId"] = parent
            return try JSONDecoder().decode(CampusItem.self,from:JSONSerialization.data(withJSONObject:input))
        }
        var poll = try item()
        let option = try item(parent:21)
        XCTAssertEqual(poll.ballotPhase(at:before),.open)
        XCTAssertEqual(poll.ballotPhase(at:time),.verifying)
        XCTAssertEqual(try item(closed:true).ballotPhase(at:before),.finished)
        XCTAssertEqual(try item(voted:true).ballotPhase(at:before),.voted)
        XCTAssertTrue(poll.canSupport(option,at:before))
        XCTAssertFalse(poll.canSupport(option,at:time))
        XCTAssertFalse(try poll.canSupport(item(parent:22),at:before))
        XCTAssertFalse(try poll.canSupport(item(parent:21,status:"WITHDRAWN"),at:before))
        XCTAssertTrue(poll.matchesBallot(" unipo "))
        XCTAssertFalse(poll.matchesBallot("每人一票"))
        XCTAssertFalse(try item(status:"PENDING").matchesBallot("湖边"))
        poll.choiceUnavailable = true
        XCTAssertEqual(poll.ballotPhase(at:before),.removedChoice)
        XCTAssertFalse(poll.canSupport(option,at:before))
    }
}
