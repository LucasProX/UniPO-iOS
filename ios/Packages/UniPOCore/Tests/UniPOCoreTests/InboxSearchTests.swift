import Foundation
import XCTest
@testable import UniPOCore

private actor SearchPages: InboxSearching {
    var replies: [InboxSearchPage]
    var cursors = [String?]()
    var paused: CheckedContinuation<Void,Never>?
    var hold: Bool
    init(_ pages: [InboxSearchPage], hold: Bool = false) { replies = pages; self.hold = hold }
    func waiting() -> Bool { paused != nil }
    func resume() { paused?.resume(); paused = nil }
    func inboxSearch(_ filter: InboxFilter, in area: InboxArea, cursor: String?) async throws -> InboxSearchPage {
        cursors.append(cursor)
        guard !replies.isEmpty else { throw URLError(.badServerResponse) }
        let page = replies.removeFirst()
        if hold { hold = false; await withCheckedContinuation { paused = $0 } }
        return page
    }
}

final class InboxSearchTests: XCTestCase {
    private func hit(_ id: Int64, group: Bool = false, kind: String = "TEXT", source: String? = nil) -> InboxHit {
        let name = kind == "NAME"
        return .init(id:id,title:"书桌旁",uid:group ? nil : "90123456",avatarUrl:nil,theme:group ? .cat : nil,
                     messageId:name ? nil : id + 100,kind:kind,excerpt:name ? "" : "明日",sourceType:source,
                     matchedAt:name ? nil : "2026-12-21T08:00:00+08:00")
    }
    private func page(_ values:[InboxHit], _ next: String? = nil) -> InboxSearchPage {
        .init(items:values,nextCursor:next,hasMore:next != nil,limit:12)
    }
    func testScopeAndPrivateRequest() throws {
        let filter = InboxFilter(text:"  资料  ",kind:.file,sourceType:"MARKET",sourceID:72)
        let payload = try filter.request(for:.direct,cursor:"one")
        XCTAssertEqual(payload["text"] as? String,"资料")
        XCTAssertEqual(payload["kind"] as? String,"FILE")
        XCTAssertEqual(payload["sourceId"] as? Int64,72)
        XCTAssertFalse(filter.description.contains("资料"))
        XCTAssertThrowsError(try filter.request(for:.groups,cursor:nil))
        XCTAssertThrowsError(try InboxFilter(text:"",kind:.poll).request(for:.direct,cursor:nil))
        XCTAssertThrowsError(try filter.request(for:.direct,cursor:""))
        for bad in [InboxFilter(text:"  "),InboxFilter(text:"检\n索"),InboxFilter(text:String(repeating:"😀",count:31)),
                    InboxFilter(text:"文字",sourceID:1),InboxFilter(text:"",sourceType:"GROUP",sourceID:0),
                    InboxFilter(text:"",kind:.poll,sourceType:"POST")] {
            XCTAssertFalse(bad.valid)
        }
    }
    func testResourceSearchIsIndependentOfTopicAndDirectAttachments() throws {
        let filter = InboxFilter(text:"",sourceType:"RESOURCE",sourceID:87)
        let request = try filter.request(for:.direct,cursor:nil)
        XCTAssertEqual(request["sourceType"] as? String,"RESOURCE")
        XCTAssertEqual(request["sourceId"] as? Int64,87)
        XCTAssertEqual(request["kind"] as? String,"ALL")
        XCTAssertFalse(filter.includes(.groups))
        XCTAssertNoThrow(try hit(2,source:"RESOURCE").validate(for:filter,in:.direct))
        XCTAssertThrowsError(try hit(2,kind:"FILE",source:"CIRCLE").validate(for:filter,in:.direct))
        XCTAssertFalse(InboxFilter(text:"",kind:.poll,sourceType:"RESOURCE").valid)
        XCTAssertFalse(SourceIntent.resource(0).searchable)
        XCTAssertNotEqual(SourceIntent.topic(87).key,SourceIntent.resource(87).key)

        func line(_ type:String, _ id:Int64) -> MessageView {
            let source = MessageSource(type:type,id:id,title:"期末复习",priceCents:nil,circleName:"自习室",circleId:4)
            return MessageView(id:5,conversationId:6,senderId:3,receiverId:7,content:"请问",read:false,
                               createdAt:nil,source:source)
        }
        let query = DirectHistoryQuery(6,text:"",type:"RESOURCE",sourceID:87)
        XCTAssertTrue(query.valid)
        XCTAssertTrue(query.accepts(line("RESOURCE",87)))
        XCTAssertFalse(query.accepts(line("RESOURCE",98)))
        XCTAssertFalse(query.accepts(line("CIRCLE",87)))
        XCTAssertTrue(DirectHistoryQuery(6,text:"",type:"REFERENCE").accepts(line("RESOURCE",87)))
        XCTAssertFalse(DirectHistoryQuery(6,text:"",kind:"FILE").accepts(line("RESOURCE",87)))
    }

    func testResourceDraftRequiresServerConfirmedPeerFileAndCircle() throws {
        func file(_ id:Int64 = 87, circle:Int64 = 4, uid:String = "90123456") -> ChannelFile {
            ChannelFile(favorite:nil,id:id,circleId:circle,
                        author:CampusPerson(id:3,uid:uid,nickname:"花",avatarUrl:nil),
                        title:"旧的标题",description:"内部笔记",fileName:"private.pdf",contentType:"application/pdf",
                        sizeBytes:321,canDelete:false,createdAt:"2026-12-23T10:00:00+08:00")
        }
        for viewer in [nil,0,3] as [Int64?] { XCTAssertNil(ResourceInquiry(file:file(),viewer:viewer)) }
        for invalid in [file(0),file(circle:-1),file(uid:" ")] {
            XCTAssertNil(ResourceInquiry(file:invalid,viewer:8))
        }
        let inquiry = try XCTUnwrap(ResourceInquiry(file:file(),viewer:8))
        let valid = try JSONDecoder().decode(ConversationView.self,from:Data(
            #"{"id":6,"peer":{"id":3,"uid":"90123456","nickname":"花","role":"USER","level":1},"draftSource":{"type":"RESOURCE","id":87,"title":"复习路线","circleName":"自习室","circleId":4,"thumbnailUrl":"/private","priceCents":500,"itemNote":"hidden","fileName":"private.pdf","url":"private"}}"#.utf8))
        let draft = try XCTUnwrap(inquiry.verified(valid).draftSource)
        XCTAssertEqual(draft.intent,inquiry.source)
        XCTAssertEqual(draft.label,"圈内文件 · 自习室")
        XCTAssertEqual(draft.resourceLink,.resource(4,87))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(draft)) as? [String:Any])
        XCTAssertEqual(Set(fields.keys),["type","id","title","circleName","circleId"])
        XCTAssertEqual(fields["title"] as? String,"复习路线")
        let wrongUpload = try XCTUnwrap(ResourceInquiry(file:file(uid:"different"),viewer:8))
        XCTAssertThrowsError(try wrongUpload.verified(valid))
        var candidate = valid
        candidate.latestSource = draft
        candidate.draftSource = nil
        XCTAssertThrowsError(try inquiry.verified(candidate))
        for (kind,id,circle,name,title) in [
            ("CIRCLE",87,4,"圈","标题"),("RESOURCE",88,4,"圈","标题"),("RESOURCE",87,5,"圈","标题"),
            ("RESOURCE",0,4,"圈","标题"),("RESOURCE",87,0,"圈","标题"),
            ("RESOURCE",87,4," ","标题"),("RESOURCE",87,4,"圈",""),
        ] {
            let mismatch = MessageSource(type:kind,id:Int64(id),title:title,priceCents:nil,circleName:name,circleId:Int64(circle))
            candidate.draftSource = mismatch
            XCTAssertThrowsError(try inquiry.verified(candidate))
            if kind != "RESOURCE" || id <= 0 || circle <= 0 { XCTAssertNil(mismatch.resourceLink) }
        }
    }
    func testSearchEvidenceCannotMoveAcrossScopes() throws {
        let text = InboxFilter(text:"书桌")
        XCTAssertNoThrow(try hit(2,kind:"NAME").validate(for:text,in:.direct))
        XCTAssertThrowsError(try hit(2,kind:"NAME").validate(for:text,in:.groups))
        let poll = InboxFilter(text:"",kind:.poll)
        XCTAssertNoThrow(try hit(2,group:true,kind:"POLL").validate(for:poll,in:.groups))
        XCTAssertThrowsError(try hit(2,kind:"POLL").validate(for:poll,in:.direct))
        let source = InboxFilter(text:"",sourceType:"MARKET")
        XCTAssertThrowsError(try hit(5,source:"GROUP").validate(for:source,in:.direct))
        XCTAssertThrowsError(try hit(5,kind:"NAME",source:"MARKET").validate(for:source,in:.direct))
        XCTAssertNoThrow(try hit(5,source:"MARKET").validate(for:source,in:.direct))
    }
    @MainActor func testSparseMatchesManualResumeAndCursorCycle() async {
        let source = SearchPages([page([],"a"),page([],"b"),page([],"c"),page([hit(2),hit(2)],"d"),
                                  page([hit(2),hit(5)],"e"),page([hit(7)],"b")])
        let results = InboxMatches(.direct,api:source)
        let filter = InboxFilter(text:"书")
        await results.search(filter)
        XCTAssertTrue(results.fetched && results.hasMore && results.items.isEmpty)
        await results.search(filter,more:true)
        XCTAssertEqual(results.items.map(\.id),[2])
        await results.search(filter,more:true)
        XCTAssertEqual(results.items.map(\.id),[2,5])
        await results.search(filter,more:true)
        XCTAssertTrue(results.items.isEmpty)
        XCTAssertFalse(results.hasMore)
        XCTAssertNotNil(results.issue)
        let actual = await source.cursors
        XCTAssertEqual(actual,[nil,"a","b","c","d","e"])
    }
    @MainActor func testLateResultsAfterNewFilterAndLock() async {
        let source = SearchPages([page([hit(3)]),page([hit(7)])],hold:true)
        let results = InboxMatches(.direct,api:source)
        let stale = Task { await results.search(InboxFilter(text:"甲")) }
        while !(await source.waiting()) { await Task.yield() }
        await results.search(InboxFilter(text:"乙"))
        await source.resume()
        await stale.value
        XCTAssertEqual(results.items.map(\.id),[7])
        results.reset()
        XCTAssertNil(results.filter)
        XCTAssertTrue(results.items.isEmpty)
        XCTAssertFalse(results.fetched || results.loading)
    }
    @MainActor func testRecheckRestoresDepthAndDropsRemovedHitWithoutClearingPeople() async {
        let query = InboxFilter(text:"书")
        let rooms = InboxMatches(.groups,api:SearchPages([
            page([hit(1,group:true)],"a"),page([hit(2,group:true)],"b"),
            page([hit(1,group:true)],"n"),page([hit(3,group:true)],"m")
        ]))
        let people = InboxMatches(.direct,api:SearchPages([page([hit(9)])]))
        await people.search(query)
        await rooms.search(query)
        await rooms.search(query,more:true)
        XCTAssertEqual(rooms.items.map(\.id),[1,2])
        await rooms.recheck()
        XCTAssertEqual(rooms.items.map(\.id),[1,3])
        XCTAssertTrue(rooms.hasMore)
        XCTAssertEqual(people.items.map(\.id),[9])
        await rooms.recheck()
        XCTAssertTrue(rooms.items.isEmpty)
        XCTAssertNotNil(rooms.issue)
        XCTAssertEqual(people.items.map(\.id),[9])
    }
    @MainActor func testWithdrawalImmediatelyScrubsMatchingMessageAndResetCancelsDelayedWork() async {
        let source = SearchPages([page([hit(3,kind:"FILE"),hit(8,kind:"FILE")])])
        let results = InboxMatches(.direct,api:source)
        await results.search(InboxFilter(text:"",kind:.file))
        results.withdraw(thread:8,message:108)
        XCTAssertEqual(results.items.map(\.id),[3])
        results.reset()
        await Task.yield()
        XCTAssertTrue(results.items.isEmpty)
        XCTAssertNil(results.filter)
    }
    func testOnlyQuotePersistsInDraft() throws {
        let source = try JSONDecoder().decode(MessageSource.self,from:Data(
            #"{"id":2,"type":"MARKET","title":"入门书","priceCents":4500,"thumbnailUrl":"/api/media/7/content?size=360","itemNote":"教材 · 九成新"}"#.utf8))
        XCTAssertEqual(source.itemNote,"教材 · 九成新")
        XCTAssertEqual(MediaURL.localID(source.thumbnailUrl),7)
        let stored = try JSONEncoder().encode(source.snapshot)
        let decoded = try JSONDecoder().decode(MessageSource.self,from:stored)
        XCTAssertNil(decoded.thumbnailUrl)
        XCTAssertNil(decoded.itemNote)
        XCTAssertEqual(decoded.priceCents,4500)
        XCTAssertEqual(decoded.intent,source.intent)
    }
    func testSingleReferencePreservesTextAndFileRestrictions() throws {
        let query = DirectHistoryQuery(6,text:"  课件 ",type:"CIRCLE",sourceID:8,kind:"FILE")
        let body = try query.body(cursor:"second")
        XCTAssertEqual(body["text"] as? String, "课件")
        XCTAssertEqual(body["kind"] as? String, "FILE")
        XCTAssertEqual(body["sourceType"] as? String, "CIRCLE")
        XCTAssertEqual(body["sourceId"] as? Int64, 8)
        XCTAssertEqual(body["cursor"] as? String, "second")
        XCTAssertFalse(query.description.contains("课件"))
        let file = DirectFile(kind:"FILE",name:"课件.pdf",contentType:"application/pdf",sizeBytes:78)
        func line(_ type: String, id: Int64 = 8, thread: Int64 = 6, withFile: Bool = true) -> MessageView {
            let source = MessageSource(type:type,id:id,title:"资料",priceCents:nil,circleName:nil,circleId:nil)
            return MessageView(id:12,conversationId:thread,senderId:3,receiverId:7,content:"课件",read:false,
                               createdAt:nil,source:source,attachment:withFile ? file : nil)
        }
        XCTAssertTrue(query.accepts(line("CIRCLE")))
        XCTAssertFalse(query.accepts(line("CIRCLE",id:9)))
        XCTAssertFalse(query.accepts(line("MARKET")))
        XCTAssertFalse(query.accepts(line("CIRCLE",thread:7)))
        XCTAssertFalse(query.accepts(line("CIRCLE",withFile:false)))
        XCTAssertFalse(query.accepts(line("CIRCLE").recalled))
        let any = DirectHistoryQuery(6,text:"",type:"REFERENCE")
        XCTAssertTrue(any.accepts(line("POST")))
        XCTAssertTrue(any.accepts(line("GROUP")))
        XCTAssertFalse(any.accepts(line("MARKET",id:0)))
    }
    func testDirectSearchDoesNotBroadenMalformedScopes() {
        for query in [DirectHistoryQuery(7,text:""), DirectHistoryQuery(-3,text:"word"),
                      DirectHistoryQuery(7,text:"课件",sourceID:8), DirectHistoryQuery(7,text:"",type:"POST",sourceID:0),
                      DirectHistoryQuery(7,text:"",type:"REFERENCE",sourceID:9),
                      DirectHistoryQuery(7,text:"",type:"unknown"),DirectHistoryQuery(7,text:"",kind:"POLL"),
                      DirectHistoryQuery(7,text:String(repeating:"🌈",count:31))] {
            XCTAssertThrowsError(try query.body(cursor:nil))
        }
    }
    func testDirectContextMustMatchViewerAndPeer() throws {
        let thread = try JSONDecoder().decode(ConversationView.self,from:Data(
            #"{"id":6,"peer":{"id":3,"uid":"90123456","nickname":"花","role":"USER","level":1}}"#.utf8))
        let received = MessageView(id:4,conversationId:6,senderId:3,receiverId:7,content:"你好",read:false,createdAt:nil)
        let sent = MessageView(id:5,conversationId:6,senderId:7,receiverId:3,content:"早上好",read:false,createdAt:nil)
        let unknown = MessageView(id:6,conversationId:6,senderId:9,receiverId:7,content:"",read:false,createdAt:nil)
        XCTAssertTrue(received.belongs(to:thread,viewer:7))
        XCTAssertTrue(sent.belongs(to:thread,viewer:7))
        XCTAssertFalse(received.belongs(to:thread,viewer:nil))
        XCTAssertFalse(received.belongs(to:thread,viewer:8))
        XCTAssertFalse(unknown.belongs(to:thread,viewer:7))
    }
    func testChatExcerptStartsNearMatchWithoutSplittingComposedCharacters() {
        let excerpt = ChatExcerpt("很久以前的内容🇨🇳👩🏾‍🎓🙂pDf资料\r\n下周",term:" PDF ",compact:true)
        XCTAssertEqual(excerpt.before,"…🇨🇳👩🏾‍🎓🙂")
        XCTAssertEqual(excerpt.match,"pDf")
        XCTAssertEqual(excerpt.after,"资料 下周")
        XCTAssertFalse(excerpt.description.contains("资料"))
        XCTAssertEqual(ChatExcerpt("首行\n第二行",term:"").before,"首行 第二行")
        XCTAssertEqual(ChatExcerpt("话题",term:"话题").before,"")
        XCTAssertEqual(ChatExcerpt("话题",term:"另一个").match,"")
    }
}
