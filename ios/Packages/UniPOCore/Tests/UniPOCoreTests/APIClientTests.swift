import Foundation
import XCTest
@testable import UniPOCore

private final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    static var headers: [String:String]?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: Self.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

private actor RejectionRecorder {
    var revisions: [UInt64] = []
    func record(_ revision: UInt64) { revisions.append(revision) }
}

private final class Delayed401Protocol: URLProtocol {
    static var onRequest: ((Delayed401Protocol) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.onRequest?(self) }
    override func stopLoading() {}
    func reject() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"code":"AUTH_UNAUTHENTICATED","message":"","data":null}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class APIClientTests: XCTestCase {
    func testSchoolPolicyFiltersActualPublishingMethodsWithoutSendingDrafts() async throws {
        let api = client()
        await api.setAccessToken("school-token",revision:17)
        StubProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertTrue(request.url?.path.hasSuffix("/school/word-list") == true)
            XCTAssertNil(request.url?.query)
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.httpBodyStream)
            return (200,try self.successBody(["schoolId":1,"version":1,"terms":["校内代跑Ａ"],"canEdit":false]))
        }
        _ = try await api.schoolWordList(school:1,expectedRevision:17)
        StubProtocol.handler = { _ in XCTFail("草稿不应离开本机"); throw URLError(.badURL) }
        let draft = "校内代跑a"
        let actions: [() async throws -> Void] = [
            { _ = try await api.createPost(title:draft,content:"正文") },
            { _ = try await api.updatePost(id:1,title:"新标题",content:draft,tags:[],images:[],link:nil) },
            { _ = try await api.addComment(postId:12,content:draft,parentId:11) },
            { _ = try await api.postTopic(3,title:draft,content:"正文") },
            { _ = try await api.postTopic(3,parent:4,title:"",content:draft) },
            { _ = try await api.sharePathwayStory(topic:"jobs",key:UUID(),question:false,studyYear:2,
                                                   happened:Date(),title:"经验",content:draft,expectedSchoolId:1) }
        ]
        for action in actions {
            do { try await action(); XCTFail("应在本机拦下") }
            catch let issue as ToolIssue { XCTAssertTrue(issue.localizedDescription.contains(draft)) }
        }
        do { _ = try await api.checkPublication(["正常文本"],school:2); XCTFail("不应套用上个学校的规则") }
        catch is ToolIssue {}
        await api.setAccessToken("other-token",revision:18)
        let fresh = try await api.checkPublication([draft],school:2)
        XCTAssertEqual(fresh,18)
    }

    func testFirstMissingPolicyFallsBackButKnownVersionNeedsSync() async throws {
        let api = client()
        await api.setAccessToken("reader",revision:7)
        StubProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertNil(request.url?.query)
            return (404,Data(#"{"code":"NOT_FOUND","message":"未开放","data":null}"#.utf8))
        }
        do { _ = try await api.schoolWordList(school:1,expectedRevision:7); XCTFail("模拟服务未开放") }
        catch {}
        let checked = try await api.checkPublication(["四六级报名"],school:1)
        XCTAssertEqual(checked,7)
        do { _ = try await api.checkPublication(["代考包过"]); XCTFail("内置基础词库") }
        catch is ToolIssue {}
        do { _ = try await api.schoolWordList(school:1,expectedRevision:7,requiredVersion:9); XCTFail("版本未同步") }
        catch {}
        do { _ = try await api.checkPublication(["普通内容"]); XCTFail("不能继续使用过期策略") }
        catch let issue as ToolIssue { XCTAssertTrue(issue.localizedDescription.contains("同步")) }
        StubProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod,"GET")
            return (200,try self.successBody(["schoolId":1,"version":9,"terms":[],"canEdit":false]))
        }
        let ready = try await api.checkPublication(["代考包过"],school:1)
        XCTAssertEqual(ready,7)
    }

    func testReportEvidenceValidatesDistinctIDsAndUsesTheOpeningSchool() async throws {
        let api = client()
        await api.setAccessToken("reporter",revision:2)
        StubProtocol.handler = { _ in XCTFail("无效证据不能提交"); throw URLError(.badURL) }
        let invalid: [[Int64]] = [[0],[1,1],[1,2,3,4]]
        for ids in invalid {
            do { _ = try await api.reportPost(id:12,category:.privacy,detail:nil,evidenceIds:ids); XCTFail() }
            catch is ToolIssue {}
        }
        StubProtocol.handler = { request in
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
            XCTAssertTrue(request.url?.path.hasSuffix("/posts/12/report") == true)
            XCTAssertEqual(request.httpMethod,"POST")
            XCTAssertEqual(body["category"] as? String,"privacy")
            XCTAssertEqual(body["expectedSchoolId"] as? Int,6)
            XCTAssertEqual(body["evidenceIds"] as? [Int],[7,4,8])
            return (200,try self.successBody(["id":19,"status":"PENDING"]))
        }
        let result = try await api.reportPost(id:12,category:.privacy,detail:nil,evidenceIds:[7,4,8],
                                              expectedSchoolId:6,expectedRevision:2)
        XCTAssertEqual(result.id,19)
    }

    private func client() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return APIClient(session: URLSession(configuration: config))
    }

    private func unauthorizedBody() -> Data {
        Data(#"{"code":"AUTH_UNAUTHENTICATED","message":"请先登录","data":null}"#.utf8)
    }

    func testMarketInquiryPostsOnlyTheSourceAndPeerAndNeverFallsBackToPlainChat() async throws {
        let api = client(), itemID: Int64 = 9_007_199_254_740_993
        await api.setAccessToken("fixture",revision:12)
        let seller = CampusPerson(id:3,uid:"90123456",nickname:"花",avatarUrl:nil)
        let buyer = CampusPerson(id:7,uid:"buyer",nickname:"小林",avatarUrl:nil)
        func inquiry(_ status: String) throws -> MarketInquiry {
            let deal = MarketMeeting(id:54,itemId:itemID,title:"台灯",priceCents:0,buyer:buyer,seller:seller,
                status:status,selling:false,meetAt:"2027-02-14T12:30:00+08:00",place:"东门",listingCents:0,
                proposedBySeller:false,revision:0,receivedAt:nil,myThanks:nil,peerThanks:nil)
            return try XCTUnwrap(MarketInquiry(meeting:deal,viewer:7))
        }
        let active = try inquiry("REQUESTED"), cancelled = try inquiry("CANCELLED")
        let peer: [String:Any] = ["id":3,"uid":seller.uid,"nickname":"花","role":"USER","level":1]
        let card: [String:Any] = ["type":"MARKET","id":itemID,"title":"台灯","priceCents":0,
                                  "thumbnailUrl":"/preview","itemNote":"东门"]
        let valid = try successBody(["id":19,"peer":peer,"draftSource":card] as [String:Any])
        let plain = try successBody(["id":19,"peer":peer,"latestSource":card] as [String:Any])
        var calls = 0
        StubProtocol.handler = { request in
            calls += 1
            XCTAssertTrue(request.url?.path.hasSuffix("/messages/conversations") == true)
            XCTAssertEqual(request.httpMethod,"POST")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
            XCTAssertEqual(body["peerUid"] as? String,seller.uid)
            if calls == 3 {
                XCTAssertEqual(Set(body.keys),["peerUid"])
            } else {
                XCTAssertEqual(Set(body.keys),["sourceId","sourceType","peerUid"])
                XCTAssertEqual((body["sourceId"] as? NSNumber)?.int64Value,itemID)
                XCTAssertEqual(body["sourceType"] as? String,"MARKET")
            }
            return (200,calls == 1 ? valid : plain)
        }
        let thread = try await api.marketConversation(active,expectedRevision:12)
        XCTAssertEqual(thread.draftSource?.priceCents,0)
        XCTAssertEqual(thread.draftSource?.thumbnailUrl,"/preview")
        do { _ = try await api.marketConversation(active,expectedRevision:12); XCTFail() }
        catch let error as URLError { XCTAssertEqual(error.code,.cannotParseResponse) }
        XCTAssertEqual(calls,2)
        let ordinary = try await api.marketConversation(cancelled,expectedRevision:12)
        XCTAssertNil(ordinary.draftSource)
        await api.setAccessToken("another-fixture",revision:13)
        for request in [active,cancelled] {
            do { _ = try await api.marketConversation(request,expectedRevision:12); XCTFail() }
            catch is CancellationError {}
        }
        XCTAssertEqual(calls,3)
    }

    func testMarketPricePreconditionIsSendOnlyForTextAndMultipartIncludingZero() async throws {
        let api = client()
        await api.setAccessToken("fixture",revision:4)
        let peer: [String:Any] = ["id":3,"uid":"90123456","nickname":"花","role":"USER","level":1]
        let reference: [String:Any] = ["type":"MARKET","id":9,"title":"台灯","priceCents":16900]
        let draft = try successBody(["id":19,"peer":peer,"draftSource":reference] as [String:Any])
        let failure = Data(#"{"code":"SOURCE_PRICE_CHANGED","message":"标价有变化","data":null}"#.utf8)
        let old = MessageSource(type:"MARKET",id:9,title:"台灯",priceCents:12900,circleName:nil,circleId:nil)
        let free = MessageSource(type:"MARKET",id:9,title:"台灯",priceCents:0,circleName:nil,circleId:nil)
        let unrelated = MessageSource(type:"POST",id:9,title:"台灯",priceCents:12900,circleName:nil,circleId:nil)
        XCTAssertNil(old.intent.expectedSourcePriceCents)
        XCTAssertNil(unrelated.sendingIntent().expectedSourcePriceCents)
        XCTAssertEqual(Set([old.intent,old.sendingIntent(),free.sendingIntent()]).count,1)
        var requests = 0
        StubProtocol.handler = { request in
            requests += 1
            let url = try XCTUnwrap(request.url)
            XCTAssertNil(url.query)
            let data = try self.requestBody(request)
            if url.path.hasSuffix("/attachments") {
                let body = String(decoding:data,as:UTF8.self)
                XCTAssertTrue(body.contains("name=\"expectedSourcePriceCents\"\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n0\r\n"))
                XCTAssertTrue(body.contains("name=\"sourceType\""))
                XCTAssertFalse(body.contains("台灯"))
                return (409,failure)
            }
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
            if url.path.hasSuffix("/messages/conversations") {
                XCTAssertEqual(Set(fields.keys),["sourceId","sourceType","peerUid"])
                return (200,draft)
            }
            XCTAssertTrue(url.path.hasSuffix("/messages/conversations/19/messages"))
            XCTAssertEqual(Set(fields.keys),["content","clientMessageId","sourceType","sourceId","expectedSourcePriceCents"])
            XCTAssertEqual(fields["expectedSourcePriceCents"] as? Int,12900)
            XCTAssertEqual(fields["sourceType"] as? String,"MARKET")
            return (409,failure)
        }
        do {
            _ = try await api.sendMessage(conversationId:19,content:"可以面交吗",clientMessageId:"send1",
                                          source:old.sendingIntent(revision:4))
            XCTFail()
        } catch APIError.server("SOURCE_PRICE_CHANGED",_,409) {}
        let result = try await api.marketDraft(peerUID:"90123456",item:9,revision:4)
        XCTAssertEqual(result.draftSource?.priceCents,16900)
        let file = try RoomFile(name:"size.txt",data:Data("尺寸".utf8))
        do {
            _ = try await api.sendDirectFile(conversationID:19,caption:"",key:"send2",source:free.sendingIntent(revision:4),file:file)
            XCTFail()
        } catch APIError.server("SOURCE_PRICE_CHANGED",_,409) {}
        await api.setAccessToken("different-fixture",revision:5)
        do { _ = try await api.marketDraft(peerUID:"90123456",item:9,revision:4); XCTFail() }
        catch is CancellationError {}
        do {
            _ = try await api.sendDirectFile(conversationID:19,caption:"",key:"send3",source:old.sendingIntent(revision:4),file:file)
            XCTFail()
        } catch is CancellationError {}
        XCTAssertEqual(requests,3)
    }

    func testResourceConversationSendsOnlyIntentAndSearchesTheOriginalFile() async throws {
        let api = client(), fileID: Int64 = 9_007_199_254_740_993
        let origin: [String:Any] = ["type":"RESOURCE","id":fileID,"title":"复习要点","circleName":"互助","circleId":4]
        let peer: [String:Any] = ["id":3,"uid":"90123456","nickname":"花","role":"USER","level":1]
        let line: [String:Any] = ["id":23,"conversationId":19,"senderId":7,"receiverId":3,
                                  "content":"请问第四章","clientMessageId":"message-23","source":origin]
        let draft = try successBody(["id":19,"peer":peer,"draftSource":origin] as [String:Any])
        let sent = try successBody(line)
        let linked = try successBody(["items":[["id":19,"peer":peer,"matchedMessage":line] as [String:Any]],
                                      "hasMore":false,"limit":20] as [String:Any])
        var paths = [String]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            paths.append(url.lastPathComponent)
            if url.path.hasSuffix("/messages/conversations/by-source") {
                XCTAssertEqual(request.httpMethod,"GET")
                XCTAssertEqual(url.query,"sourceType=RESOURCE&sourceId=\(fileID)")
                return (200,linked)
            }
            XCTAssertEqual(request.httpMethod,"POST")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
            XCTAssertEqual(body["sourceType"] as? String,"RESOURCE")
            XCTAssertEqual((body["sourceId"] as? NSNumber)?.int64Value,fileID)
            if url.path.hasSuffix("/messages/conversations") {
                XCTAssertEqual(Set(body.keys),["peerUid","sourceId","sourceType"])
                XCTAssertEqual(body["peerUid"] as? String,"90123456")
                return (200,draft)
            }
            XCTAssertTrue(url.path.hasSuffix("/messages/conversations/19/messages"))
            XCTAssertEqual(Set(body.keys),["content","clientMessageId","sourceId","sourceType"])
            XCTAssertEqual(body["content"] as? String,"请问第四章")
            return (200,sent)
        }
        let thread = try await api.createConversation(peerUid:"90123456",source:.resource(fileID))
        XCTAssertEqual(paths,["conversations"])
        XCTAssertEqual(thread.draftSource?.resourceLink,.resource(4,fileID))
        let message = try await api.sendMessage(conversationId:19,content:"请问第四章",
                                                clientMessageId:"message-23",source:thread.draftSource?.intent)
        XCTAssertNil(message.attachment)
        XCTAssertEqual(message.source?.resourceLink,.resource(4,fileID))
        let result = try await api.linkedConversations(type:"RESOURCE",id:fileID)
        XCTAssertEqual(result.items.first?.matchedMessage?.source?.resourceLink,.resource(4,fileID))
        XCTAssertEqual(paths,["conversations","messages","by-source"])
    }

    func testCampusReportUsesRequestedYearWithoutReusingCachedData() async throws {
        let api = client()
        let body = try successBody(["year":2026,"attended":4,"mutual":5,"completed":6,"stories":7,"badges":8,"replies":9])
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            XCTAssertEqual(request.url?.query,"term=autumn")
            return (200,body)
        }
        let result = try await api.campusYear(2026,term:"autumn")
        XCTAssertEqual(result.attended,4)
        do { _ = try await api.campusYear(2025,term:"autumn"); XCTFail() }
        catch let error as URLError { XCTAssertEqual(error.code,.cannotParseResponse) }
    }

    func testCampusSearchIsOnlySentOnPublicBoardsAndPreservedAcrossPages() async throws {
        let api = client()
        let response = try successBody(["items":[],"hasMore":false,"limit":20,"canReview":false] as [String:Any])
        var requests = [[String:String]]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertTrue(url.path.hasSuffix("/campus/entries"))
            XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            XCTAssertFalse(url.absoluteString.contains("+"))
            let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            requests.append(Dictionary(uniqueKeysWithValues:items.map { ($0.name,$0.value ?? "") }))
            return (200,response)
        }
        for kind in [CampusKind.poll,.cat,.dish,.place] {
            _ = try await api.campusPage(kind:kind,q:" C++ & 打印 ")
            _ = try await api.campusPage(kind:kind,mode:"latest",tag:"分类",cursor:"page+2",q:" C++ & 打印 ")
            XCTAssertEqual(requests.last,["kind":kind.rawValue,"mode":"latest","q":"C++ & 打印","tag":"分类","cursor":"page+2"])
        }
        _ = try await api.campusPage(kind:.poll,mode:"participated",q:"我投过")
        XCTAssertEqual(requests.last?["q"],"我投过")
        _ = try await api.campusPage(kind:.poll,mode:"mine",q:"私人")
        _ = try await api.campusPage(kind:.poll,mode:"queue",q:"审核")
        _ = try await api.campusPage(kind:.cat,parentId:7,q:"子项")
        _ = try await api.campusPage(kind:.dish,q:" \t ")
        for kind in [CampusKind.entry,.story,.review] { _ = try await api.campusPage(kind:kind,q:"子项") }
        XCTAssertTrue(requests.suffix(7).allSatisfy { $0["q"] == nil })
        do { _ = try await api.campusPage(kind:.place,q:String(repeating:"🦢",count:61)); XCTFail() } catch {}
        XCTAssertEqual(requests.count,16)
    }

    func testCampusCardPickerKeepsServerMatchesFromTheSubtitleOrBody() async throws {
        let api = client()
        let item: [String:Any] = [
            "id":7, "kind":"DISH", "title":"豆花", "subtitle":"北一食堂", "category":"小吃", "body":"一楼", "status":"LIVE",
            "points":0, "samples":0, "mine":false, "voted":false, "closed":false, "flagged":false,
            "reasons":[], "submittedAt":"2026-12-29T00:00:00+08:00"
        ]
        let response = try successBody(["items":[item],"hasMore":true,"nextCursor":"next","limit":20,"canReview":false] as [String:Any])
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            XCTAssertEqual(items.first(where: { $0.name == "q" })?.value,"北一食堂")
            return (200,response)
        }
        let rows = try await api.choices(.dish,excluding:nil,text:" 北一食堂 ")
        XCTAssertEqual(rows.items.map(\.link),[.entry(7)])
        XCTAssertEqual(rows.cursor,"next")
    }

    func testPostingActivityLinksSearchAllThreeSourcesWithTheirOwnCursor() async throws {
        let api = client()
        let response = try successBody(["items":[],"hasMore":false,"limit":20] as [String:Any])
        var requests = [[String:String]]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let fields = Dictionary(uniqueKeysWithValues:items.map { ($0.name,$0.value ?? "") })
            XCTAssertTrue(url.path.hasSuffix(fields["tab"] == nil ? "/activities/mine" : "/activities/page"))
            XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            XCTAssertEqual(fields["q"],"学院 C++")
            requests.append(fields)
            return (200,response)
        }
        for (index,area) in ActivityLinkCatalog.Area.allCases.enumerated() {
            _ = try await api.activityLinkPage(area,query:ActivityFilters(" 学院 C++ "),cursor:"page+\(index)")
        }
        XCTAssertEqual(requests.map { $0["cursor"] }, ["page+0", "page+1", "page+2"])
        XCTAssertEqual(requests.map { $0["state"] ?? $0["tab"] }, ["history", "upcoming", "recommend"])
    }

    func testCampusYearUsesRequestedTermNoStoreAndRejectsMismatchedYear() async throws {
        let api = client()
        let response = try successBody(["year":2026,"attended":0,"mutual":2,"completed":0,"stories":3,"badges":1,"replies":0])
        var terms = [String]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
            XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            terms.append(try XCTUnwrap(query?.first(where: { $0.name == "term" })?.value))
            return (200,response)
        }
        for period in ["year", "spring", "autumn"] {
            _ = try await api.campusYear(2026, term:period)
        }
        do { _ = try await api.campusYear(2025); XCTFail("other year cannot be rendered") } catch {}
        do { _ = try await api.campusYear(2026,term:"summer"); XCTFail("invalid term") } catch {}
        XCTAssertEqual(terms, ["year","spring","autumn","year"])
    }

    func testActivityQueriesPreserveCategoryCursorAndPlusWithoutSendingEmptyValues() async throws {
        let api = client()
        let response = try successBody(["items":[],"hasMore":false,"limit":20] as [String:Any])
        var requests = [(String,[String:String])]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let fields = Dictionary(uniqueKeysWithValues:items.map { ($0.name,$0.value ?? "") })
            if fields["q"] != nil {
                XCTAssertFalse(url.absoluteString.contains("+"))
                XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            }
            requests.append((url.path,fields))
            return (200,response)
        }
        _ = try await api.activities(tab:"week",cursor:"c+2",q:"  C++ & 设计  ",category:.lecture)
        _ = try await api.activities(tab:"recommend",cursor:nil,q:"  ")
        _ = try await api.myActivities(state:"history",cursor:"prev",q:"报告厅")
        _ = try await api.organizedActivities(cursor:nil,q:"社团")
        _ = try await api.teamActivities(team:41,managing:true,cursor:"team-next",q:" 实践 ")
        _ = try await api.teamActivities(team:41,managing:false,q:"不发送")
        do { _ = try await api.organizedActivities(cursor:nil,q:String(repeating:"🦢",count:81)); XCTFail() } catch {}
        XCTAssertEqual(requests.count,6)
        guard requests.count == 6 else { return }
        XCTAssertTrue(requests[0].0.hasSuffix("/activities/page"))
        XCTAssertEqual(requests[0].1,["tab":"week","cursor":"c+2","q":"C++ & 设计","category":"LECTURE","limit":"20"])
        XCTAssertEqual(requests[1].1,["tab":"recommend","limit":"20"])
        XCTAssertTrue(requests[2].0.hasSuffix("/activities/mine"))
        XCTAssertEqual(requests[2].1,["state":"history","cursor":"prev","q":"报告厅","limit":"20"])
        XCTAssertTrue(requests[3].0.hasSuffix("/activities/organized"))
        XCTAssertEqual(requests[3].1,["q":"社团"])
        XCTAssertTrue(requests[4].0.hasSuffix("/activities/organized"))
        XCTAssertEqual(requests[4].1["q"],"实践")
        XCTAssertEqual(requests[4].1["teamId"],"41")
        XCTAssertEqual(requests[4].1["cursor"],"team-next")
        XCTAssertTrue(requests[5].0.hasSuffix("/activities/team/41"))
        XCTAssertNil(requests[5].1["q"])
        XCTAssertNil(requests[5].1["teamId"])
    }

    func testTeamActivityRequestRejectsAnotherOrganizationInTheSameSchool() async throws {
        let api = client()
        let event: [String:Any] = [
            "id":1, "teamId":41, "title":"校内讲座", "category":"LECTURE", "description":"介绍", "location":"报告厅",
            "startsAt":"2026-12-30T15:00:00+08:00", "endsAt":"2026-12-30T16:00:00+08:00",
            "signupDeadline":"2026-12-30T14:00:00+08:00", "organizerName":"分享社", "audienceScope":"SCHOOL",
            "audienceLabel":"全校", "registeredCount":0, "waitlistCount":0, "waitlistEnabled":false,
            "rewardXp":0, "rewardCoins":0, "phase":"OPEN", "myStatus":"NONE", "eligible":true,
            "recentAttendees":[], "checkedIn":false, "checkinOpen":false, "canManage":false,
            "requireApproval":false, "checkinRevoked":false
        ]
        let response = try successBody(["items":[event],"hasMore":false,"limit":20] as [String:Any])
        StubProtocol.handler = { _ in (200,response) }
        let good = try await api.teamActivities(team:41,managing:true,q:"讲座")
        XCTAssertEqual(good.items.first?.teamId,41)
        for managing in [false,true] {
            do { _ = try await api.teamActivities(team:42,managing:managing); XCTFail() }
            catch let error as URLError { XCTAssertEqual(error.code,.cannotParseResponse) }
        }
    }

    func testRosterSearchKeepsTermsAndCursorInBodyAndClearsToGET() async throws {
        let api = client()
        let response = try successBody(["items":[],"hasMore":false,"registeredCount":0,
                                        "waitlistCount":0,"pendingCount":0,"checkedInCount":0] as [String:Any])
        var methods = [String]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            methods.append(request.httpMethod ?? "")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            if request.httpMethod == "POST" {
                XCTAssertTrue(url.path.hasSuffix("/activities/77/registrations/search"))
                XCTAssertEqual(url.query,"filter=pending")
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
                XCTAssertEqual(body["text"] as? String,"同学-6")
                XCTAssertEqual(body["cursor"] as? String, methods.count == 1 ? nil : "opaque2")
                XCTAssertEqual(body["limit"] as? Int,50)
            } else {
                XCTAssertTrue(url.path.hasSuffix("/activities/77/registrations"))
                XCTAssertEqual(url.query,"filter=all&limit=50&cursor=opaque3")
            }
            return (200,response)
        }
        _ = try await api.activityRoster(id:77,filter:"pending",text:" 同学-6 ")
        _ = try await api.activityRoster(id:77,filter:"pending",cursor:"opaque2",text:"同学-6")
        _ = try await api.activityRoster(id:77,filter:"all",cursor:"opaque3",text:"  \n")
        do { _ = try await api.activityRoster(id:77,filter:"all",text:String(repeating:"人",count:81)); XCTFail() } catch {}
        XCTAssertEqual(methods,["POST","POST","GET"])
    }

    func testRosterActionsUseSelectedEligibilityVersionAndLegacyCanOmit() async throws {
        let api = client()
        let response = try successBody(["registrationId":5,"status":"REGISTERED","profileAvailable":false] as [String:Any])
        var actions = [String]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            actions.append(url.lastPathComponent)
            XCTAssertEqual(request.httpMethod,"POST")
            XCTAssertEqual(url.query,actions.count == 5 ? nil : "eligibilityVersion=9")
            if url.lastPathComponent == "revoke-checkin" {
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:String])
                XCTAssertEqual(body,["reason":"误签"])
            }
            return (200,response)
        }
        for action in ["approve","reject","checkin","revoke-checkin"] {
            _ = try await api.rosterAction(activityID:1,registrationID:5,action:action,
                    reason:action == "revoke-checkin" ? "误签" : nil,eligibilityVersion:9)
        }
        _ = try await api.rosterAction(activityID:1,registrationID:5,action:"approve")
        XCTAssertEqual(actions,["approve","reject","checkin","revoke-checkin","approve"])
    }

    func testListedItemGoesStraightToChatThenSellerCanChangeStatusWithoutBooking() async throws {
        let api = client()
        await api.setAccessToken("viewer-fixture",revision:14)
        let seller = CampusPerson(id:3, uid:"90123456", nickname:"同学", avatarUrl:nil)
        func lamp(_ mine: Bool, _ status: String = "LISTED", _ version: Int = 5) -> MarketItem {
            MarketItem(id:37,seller:seller,title:"台灯",description:"夹式",category:"生活用品",condition:"几乎全新",
                priceCents:1200,originalPriceCents:3200,handover:"校内面交",location:"校内",
                status:status,version:version,photos:[],favoriteCount:0,favorite:false,mine:mine,
                createdAt:"2026-10-15",updatedAt:"2026-10-15")
        }
        let peer: [String:Any] = ["id":3,"uid":seller.uid,"nickname":"同学","role":"USER","level":1]
        let source: [String:Any] = ["type":"MARKET","id":37,"title":"台灯","priceCents":1200]
        let thread = try successBody(["id":19,"peer":peer,"draftSource":source] as [String:Any])
        var calls: [String] = []
        StubProtocol.handler = { request in
            let path = try XCTUnwrap(request.url?.path)
            calls.append(path)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
            if calls.count == 1 {
                XCTAssertTrue(path.hasSuffix("/messages/conversations"))
                XCTAssertEqual(request.httpMethod,"POST")
                XCTAssertEqual(Set(body.keys),["peerUid","sourceType","sourceId"])
                XCTAssertEqual(body["peerUid"] as? String,seller.uid)
                XCTAssertEqual(body["sourceType"] as? String,"MARKET")
                XCTAssertEqual(body["sourceId"] as? Int,37)
                return (200,thread)
            }
            XCTAssertTrue(path.hasSuffix("/market/items/37/status"))
            XCTAssertEqual(request.httpMethod,"PUT")
            XCTAssertEqual(Set(body.keys),["version","status"])
            XCTAssertEqual(body["status"] as? String,"SOLD")
            XCTAssertEqual(body["version"] as? Int,5)
            let result = lamp(true, "SOLD", calls.count == 2 ? 5 : 6)
            return (200,try self.successBody(JSONSerialization.jsonObject(with: JSONEncoder().encode(result))))
        }
        let question = try XCTUnwrap(MarketInquiry(item:lamp(false), viewer:9))
        let conversation = try await api.marketConversation(question,expectedRevision:14)
        XCTAssertEqual(conversation.draftSource?.priceCents,1200)
        XCTAssertEqual(calls.count,1)
        await api.setAccessToken("seller-fixture",revision:15)
        do { _ = try await api.changeSale(lamp(true),to:"SOLD",viewer:3,expectedRevision:14); XCTFail() }
        catch is CancellationError {}
        do { _ = try await api.changeSale(lamp(true),to:"RESERVED",viewer:3,expectedRevision:15); XCTFail() }
        catch APIError.invalidURL {}
        XCTAssertEqual(calls.count,1)
        do { _ = try await api.changeSale(lamp(true),to:"SOLD",viewer:3,expectedRevision:15); XCTFail() }
        catch let error as URLError { XCTAssertEqual(error.code,.cannotParseResponse) }
        let sold = try await api.changeSale(lamp(true),to:"SOLD",viewer:3,expectedRevision:15)
        XCTAssertEqual(sold.version,6)
        XCTAssertEqual(calls.count,3)
    }

    func testMarketDeleteUsesConfirmedVersionAndDoesNotRetryOnConflict() async throws {
        let api = client()
        var versions = [String]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertTrue(url.path.hasSuffix("/market/items/37"))
            XCTAssertEqual(request.httpMethod,"DELETE")
            versions.append(url.query ?? "")
            if versions.count == 1 { return (409,Data(#"{"code":"CONFLICT","message":"版本已变化"}"#.utf8)) }
            return (200,try self.successBody(true))
        }
        do { try await api.deleteMarketItem(37,version:3); XCTFail() }
        catch APIError.server(_,_,let code) { XCTAssertEqual(code,409) }
        XCTAssertEqual(versions,["version=3"])
        do { try await api.deleteMarketItem(37,version:0); XCTFail() } catch APIError.invalidURL {}
        try await api.deleteMarketItem(37,version:8)
        XCTAssertEqual(versions,["version=3","version=8"])
    }

    private func successBody(_ data: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["code": "OK", "message": "", "data": data])
    }

    private func profileBody() throws -> Data {
        try successBody(["id": 1, "publicUid": "fixture-user", "nickname": "同学", "role": "USER", "level": 1])
    }

    private func commentBody(id: Int64 = 45) throws -> Data {
        try successBody(["id": id, "postId": 12, "content": "同一条评论",
                         "author": ["id": 1, "uid": "fixture-user", "nickname": "同学", "role": "USER", "level": 1]])
    }

    private func requestBody(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        // URLSession may replace httpBody with a stream before a URLProtocol sees it.
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: 1024)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }

    private func assertAuthorization(_ api: APIClient, equals expected: String?) async {
        let errorBody = unauthorizedBody()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), expected)
            return (401, errorBody)
        }
        _ = try? await api.me()
    }

    override func tearDown() {
        StubProtocol.handler = nil
        StubProtocol.headers = nil
        Delayed401Protocol.onRequest = nil
        super.tearDown()
    }

    func testCircleCoverAlwaysReadsWithCircleIDAndUsesOwnUploadPurpose() async throws {
        let api = client()
        await api.setAccessToken("test-circle")
        let bytes = Data([0xff,0xd8,0xff,0xe0,0x01,0xff,0xd9])
        let cover = try XCTUnwrap(CircleCover("/api/media/13/content?circle=32",circle:32))
        var actions = [String]()
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer test-circle")
            if request.httpMethod == "POST" {
                XCTAssertTrue(url.path.hasSuffix("/media/upload"))
                XCTAssertEqual(url.query,"purpose=circle_cover")
                let body = try self.requestBody(request)
                XCTAssertNotNil(body.range(of:Data("Content-Type: image/jpeg".utf8)))
                XCTAssertNotNil(body.range(of:bytes))
                actions.append("upload")
                return (200,try self.successBody(["id":13,"url":"/api/media/13/content"]))
            }
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertTrue(url.path.hasSuffix("/media/13/content"))
            XCTAssertEqual(url.query,"circle=32&size=720")
            actions.append("read")
            return (200,bytes)
        }
        let uploaded = try await api.uploadCircleCover(bytes)
        XCTAssertEqual(uploaded,13)
        StubProtocol.headers = ["Content-Type":"image/jpeg"]
        let result = try await api.circleCover(cover,pixels:720)
        XCTAssertEqual(result,bytes)
        StubProtocol.headers = ["Content-Type":"image/png"]
        do { _ = try await api.circleCover(cover,pixels:720); XCTFail("wrong cover media type") }
        catch { XCTAssertEqual((error as? URLError)?.code,.cannotDecodeContentData) }
        XCTAssertEqual(actions,["upload","read","read"])
    }

    func testProtectedImageNeedsAnExplicitMatchingHTTPType() async throws {
        let api = client()
        await api.setAccessToken("image-fixture")
        let jpeg = Data([0xff,0xd8,0xff,0xe0,0x01,0xff,0xd9])
        StubProtocol.handler = { _ in (200, jpeg) }
        StubProtocol.headers = ["content-type":"image/jpeg; charset=binary"]
        let image = try await api.communityPhoto(4, pixels: 360)
        XCTAssertEqual(image, jpeg)
        for headers in [[:], ["Content-Type":"text/plain"], ["Content-Type":"image/"]] {
            StubProtocol.headers = headers
            do {
                _ = try await api.communityPhoto(4, pixels: 360)
                XCTFail("Accepted an absent, invalid, or non-image declaration")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .cannotDecodeContentData)
            }
        }
    }

    func testCircleEditorPostsAndUpdatesTheAuthorizedCoverWithoutResettingOnTextChange() async throws {
        let api = client()
        var methods = [String]()
        var calls = [[String:Any]]()
        StubProtocol.handler = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
            calls.append(body)
            methods.append(request.httpMethod ?? "")
            var raw:[String:Any] = ["id":12,"name":"音乐","category":"","description":"一起听歌",
                 "owner":["id":9,"uid":"u9","nickname":"小夏"],"joined":true,"mine":true,
                 "memberCount":2,"topicCount":1,"resourceCount":3,"version":calls.count,
                 "createdAt":"2026-12-07T09:00:00Z"]
            if body["clearCover"] == nil { raw["cover"] = "/api/media/77/content?circle=12" }
            return (200,try self.successBody(raw))
        }
        let a = try await api.saveCircle(nil,name:"音乐",category:"",description:"一起听歌",announcement:"",coverMediaId:77,expectedSchoolId:9)
        let b = try await api.saveCircle(a,name:"新名称",category:"",description:"一起听歌",announcement:"")
        let c = try await api.saveCircle(b,name:"新名称",category:"",description:"一起听歌",announcement:"",clearCover:true)
        XCTAssertEqual(methods,["POST","PUT","PUT"])
        XCTAssertEqual(calls[0]["expectedSchoolId"] as? Int,9)
        XCTAssertNil(calls[1]["expectedSchoolId"])
        XCTAssertNil(calls[2]["expectedSchoolId"])
        XCTAssertEqual(calls[0]["coverMediaId"] as? Int,77)
        XCTAssertNil(calls[0]["clearCover"])
        XCTAssertEqual(a.coverPhoto?.media,77)
        XCTAssertEqual(b.coverPhoto,a.coverPhoto)
        XCTAssertNil(calls[1]["coverMediaId"])
        XCTAssertNil(calls[1]["clearCover"])
        XCTAssertEqual(calls[1]["version"] as? Int,1)
        XCTAssertEqual(calls[2]["version"] as? Int,2)
        XCTAssertEqual(calls[2]["clearCover"] as? Bool,true)
        XCTAssertNil(c.coverPhoto)
    }

    func testGroupEnrollmentVersionsAndExplicitNoticeReceipt() async throws {
        var calls = [[String:Any]]()
        let api = client()
        let detail = try CampusGroupTests.info("OWNER")
        StubProtocol.handler = { request in
            calls.append(try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any]))
            return (200, try self.successBody(true))
        }
        defer { StubProtocol.handler = nil }
        try await api.groupMembership(detail.room,action:"CLOSE")
        try await api.groupMembership(detail.room,action:"LEAVE")
        try await api.groupMembership(detail.room,action:"APPLY",reason:"读书会")
        try await api.groupManage(99,person:try XCTUnwrap(detail.me),decision:"MUTE",minutes:30)
        try await api.groupSeen(99,through:8)
        try await api.groupSeen(99,notice:4)
        XCTAssertEqual(calls.count,6)
        XCTAssertEqual(calls[0]["version"] as? Int,8)
        XCTAssertEqual(calls[1]["version"] as? Int,7)
        XCTAssertNil(calls[2]["version"])
        XCTAssertEqual(calls[2]["note"] as? String,"读书会")
        XCTAssertEqual(calls[3]["minutes"] as? Int,30)
        XCTAssertEqual(calls[3]["version"] as? Int,7)
        XCTAssertEqual(calls[4]["through"] as? Int,8)
        XCTAssertNil(calls[4]["noticeVersion"])
        XCTAssertNil(calls[5]["through"])
        XCTAssertEqual(calls[5]["noticeVersion"] as? Int,4)
    }

    func testGroupTextRetryAndPrivateSearch() async throws {
        var attempts = [[String:Any]]()
        let api = client()
        StubProtocol.handler = { request in
            XCTAssertNil(request.url?.query)
            attempts.append(try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any]))
            if attempts.count == 1 { throw URLError(.timedOut) }
            if request.url?.path.hasSuffix("/search") == true {
                return (200, try self.successBody(["items":[CampusGroupTests.jsonLine()],"hasMore":false,"limit":30]))
            }
            return (200,try self.successBody(CampusGroupTests.jsonLine()))
        }
        defer { StubProtocol.handler = nil }
        let key = UUID().uuidString
        _ = try? await api.groupSend(99,text:" 练习 ",clientKey:key,mention:"student-A",reply:6)
        let sent = try await api.groupSend(99,text:"练习",clientKey:key,mention:"student-A",reply:6)
        XCTAssertEqual(sent.id,7)
        XCTAssertEqual(attempts.count,2)
        XCTAssertTrue(attempts.allSatisfy { $0["content"] as? String == "练习" && $0["clientKey"] as? String == key
            && $0["replyTo"] as? Int == 6 && $0["mentionUid"] as? String == "student-A" })
        let page = try await api.roomSearch(99,kind:"MENTIONS",text:"练习")
        XCTAssertEqual(attempts.last?["text"] as? String,"练习")
        XCTAssertEqual(page.items.map(\.id),[7])
    }

    func testMessagePagesUseBoundedQueriesAndPreserveOpaqueCursors() async throws {
        let api = client()
        var requests: [(String, [String: String])] = []
        StubProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, new in new })
            requests.append((url.path, query))
            return (200, try self.successBody(["items": [], "hasMore": false, "limit": 40]))
        }
        _ = try await api.conversationPage(cursor: "c1-position", limit: 20)
        _ = try await api.messagePage(conversationId: 11, cursor: "m1-position", limit: 40)
        _ = try await api.messagePage(conversationId: 11, afterId: 77, limit: 40)
        XCTAssertEqual(requests.map { $0.0 }, ["/api/v1/messages/conversations/page",
            "/api/v1/messages/conversations/11/messages/page", "/api/v1/messages/conversations/11/messages/page"])
        XCTAssertEqual(requests[0].1, ["cursor": "c1-position", "limit": "20"])
        XCTAssertEqual(requests[1].1, ["cursor": "m1-position", "limit": "40", "markRead": "false"])
        XCTAssertEqual(requests[2].1, ["afterId": "77", "limit": "40", "markRead": "false"])
    }

    func testDirectReadRequiresAnExplicitPrivateBody() async throws {
        let api = client()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/v1/messages/conversations/11/read")
            XCTAssertNil(request.url?.query)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: self.requestBody(request)) as? [String: [Int]])
            XCTAssertEqual(body, ["messageIds": [29, 33]])
            return (200, try self.successBody(true))
        }
        defer { StubProtocol.handler = nil }
        let result = try await api.confirmDirectRead(conversationId: 11, ids: [29, 33])
        XCTAssertTrue(result)
    }

    func testMessageRetrySendsTheSameIntentAndOldResponsesStillDecode() async throws {
        let api = client(), key = UUID().uuidString
        var payloads: [[String: Any]] = []
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/messages/conversations/11/messages")
            payloads.append(try XCTUnwrap(JSONSerialization.jsonObject(with: self.requestBody(request)) as? [String: Any]))
            if payloads.count == 1 { throw URLError(.networkConnectionLost) }
            return (200, try self.successBody(["id": 9, "conversationId": 11, "senderId": 1,
                                               "receiverId": 2, "content": "同一条消息"]))
        }
        _ = try? await api.sendMessage(conversationId: 11, content: "同一条消息", clientMessageId: key)
        XCTAssertEqual(payloads.count, 1)
        let response = try await api.sendMessage(conversationId: 11, content: "同一条消息", clientMessageId: key)
        XCTAssertEqual(payloads.count, 2)
        XCTAssertTrue(payloads.allSatisfy { $0["clientMessageId"] as? String == key && $0["content"] as? String == "同一条消息" })
        XCTAssertNil(response.clientMessageId)
    }

    func testExplicitCommentRetryKeepsItsIdempotencyKeyAndPayload() async throws {
        let api = client()
        let key = UUID().uuidString
        let response = try commentBody()
        var headers: [String?] = []
        var payloads: [[String: Any]] = []
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/posts/12/comments")
            XCTAssertEqual(request.httpMethod, "POST")
            headers.append(request.value(forHTTPHeaderField: "Idempotency-Key"))
            let payload = try JSONSerialization.jsonObject(with: self.requestBody(request)) as? [String: Any]
            payloads.append(try XCTUnwrap(payload))
            if headers.count == 1 { throw URLError(.networkConnectionLost) }
            return (200, response)
        }

        do {
            _ = try await api.addComment(postId: 12, content: "同一条评论", parentId: 8, requestKey: key)
            XCTFail("Expected the first response to be lost")
        } catch let error as APIError {
            guard case .transport = error else { return XCTFail("Wrong error") }
        }
        XCTAssertEqual(headers.count, 1, "A failed write must not replay itself")
        let retried = try await api.addComment(postId: 12, content: "同一条评论", parentId: 8, requestKey: key)
        let duplicate = try await api.addComment(postId: 12, content: "同一条评论", parentId: 8, requestKey: key)
        XCTAssertTrue(headers.count == 3 && headers.allSatisfy { $0 == key })
        XCTAssertTrue(payloads.allSatisfy { ($0["content"] as? String) == "同一条评论" && ($0["parentId"] as? Int) == 8 })
        XCTAssertEqual(retried.id, duplicate.id)
    }

    func testDifferentCommentIntentKeysAreSentIndependently() async throws {
        let api = client()
        let firstKey = UUID().uuidString
        let secondKey = UUID().uuidString
        var seen: [String] = []
        StubProtocol.handler = { request in
            let key = try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key"))
            seen.append(key)
            return (200, try self.commentBody(id: key == firstKey ? 45 : 46))
        }
        let first = try await api.addComment(postId: 12, content: "同一条评论", requestKey: firstKey)
        let second = try await api.addComment(postId: 12, content: "同一条评论", requestKey: secondKey)
        XCTAssertTrue(seen == [firstKey, secondKey])
        XCTAssertNotEqual(first.id, second.id)
    }

    func testBlockAndUnblockUseThePublicUserBlockEndpoint() async throws {
        let api = client()
        var requests: [(String?, String?)] = []
        StubProtocol.handler = { request in
            requests.append((request.httpMethod, request.url?.path))
            let blocked = request.httpMethod == "POST"
            return (200, try self.successBody(["blocked": blocked, "blockedBy": false]))
        }

        let blocked = try await api.setBlocked(uid: "profile-fixture", blocked: true)
        let unblocked = try await api.setBlocked(uid: "profile-fixture", blocked: false)

        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].0, "POST")
        XCTAssertEqual(requests[0].1, "/api/v1/users/profile-fixture/block")
        XCTAssertEqual(requests[1].0, "DELETE")
        XCTAssertEqual(requests[1].1, "/api/v1/users/profile-fixture/block")
        XCTAssertEqual(blocked, BlockStatusView(blocked: true, blockedBy: false))
        XCTAssertEqual(unblocked, BlockStatusView(blocked: false, blockedBy: false))
    }

    func testNewCommentCallsWithoutAnExplicitKeyGetDistinctASCIIUUIDs() async throws {
        let api = client()
        let response = try commentBody()
        var seen: [String] = []
        StubProtocol.handler = { request in
            let key = try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertNotNil(UUID(uuidString: key))
            XCTAssertTrue((1...64).contains(key.utf8.count) && key.unicodeScalars.allSatisfy { $0.isASCII })
            seen.append(key)
            return (200, response)
        }
        _ = try await api.addComment(postId: 12, content: "同一条评论")
        _ = try await api.addComment(postId: 12, content: "同一条评论")
        XCTAssertEqual(Set(seen).count, 2)
    }

    func testComment401NotifiesOnceWithoutReplayAndExplicitRetryCanKeepItsIntentAfterRecovery() async throws {
        let api = client()
        let recorder = RejectionRecorder()
        api.setUnauthorizedHandler { await recorder.record($0) }
        await api.setAccessToken("fixture-before-recovery", revision: 7)
        let key = UUID().uuidString
        let rejected = unauthorizedBody()
        let response = try commentBody()
        var requests = 0
        StubProtocol.handler = { request in
            requests += 1
            XCTAssertTrue(request.value(forHTTPHeaderField: "Idempotency-Key") == key)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"),
                           requests == 1 ? "Bearer fixture-before-recovery" : "Bearer fixture-after-recovery")
            return requests == 1 ? (401, rejected) : (200, response)
        }
        do {
            _ = try await api.addComment(postId: 12, content: "同一条评论", requestKey: key)
            XCTFail("Expected unauthorized")
        } catch let error as APIError {
            guard case .unauthorized = error else { return XCTFail("Wrong error") }
        }
        XCTAssertEqual(requests, 1)
        let revisions = await recorder.revisions
        XCTAssertEqual(revisions, [7])
        api.advanceAuthenticationRevision(8, clearToken: true)
        await api.setAccessToken("fixture-after-recovery", revision: 8)
        _ = try await api.addComment(postId: 12, content: "同一条评论", requestKey: key)
        XCTAssertEqual(requests, 2)
        let afterRetry = await recorder.revisions
        XCTAssertEqual(afterRetry, [7])
    }

    func testCommentIntentHeaderNeverLeaksIntoOtherRequests() async throws {
        let api = client()
        let comment = try commentBody()
        let other = try successBody(true)
        StubProtocol.handler = { request in
            if request.url?.lastPathComponent == "comments", request.httpMethod == "POST" {
                XCTAssertNotNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
                return (200, comment)
            }
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            return (200, other)
        }
        _ = try await api.addComment(postId: 12, content: "同一条评论")
        _ = try? await api.comments(postId: 12)
        _ = try? await api.likePost(id: 12, liked: false)
        _ = try? await api.me()
        _ = try? await api.login(email: "fixture", password: "fixture")
    }

    func testProtectedRequestAndUploadReportOnlyTheirAuthenticationRevision() async {
        let api = client()
        let recorder = RejectionRecorder()
        api.setUnauthorizedHandler { await recorder.record($0) }
        await api.setAccessToken("fixture-access", revision: 7)
        let error = unauthorizedBody()
        StubProtocol.handler = { _ in (401, error) }
        _ = try? await api.conversations()
        _ = try? await api.uploadImage(data: Data([0xFF, 0xD8, 0xFF]))
        let revisions = await recorder.revisions
        XCTAssertEqual(revisions, [7, 7])
    }

    func testCandidatesLoginRefreshLogoutAndGuest401NeverReportCurrentAuthenticationFailure() async {
        let api = client()
        let recorder = RejectionRecorder()
        api.setUnauthorizedHandler { await recorder.record($0) }
        await api.setAccessToken("fixture-current", revision: 4)
        let error = unauthorizedBody()
        StubProtocol.handler = { _ in (401, error) }
        _ = try? await api.me(accessToken: "fixture-candidate")
        _ = try? await api.login(email: "fixture", password: "fixture")
        _ = try? await api.refresh(refreshToken: "fixture")
        _ = try? await api.requestSmsCode(phone: "fixture")
        _ = try? await api.smsLogin(phone: "fixture", code: "fixture")
        await api.logout(accessToken: "fixture-old", refreshToken: "fixture")
        api.advanceAuthenticationRevision(5, clearToken: true)
        _ = try? await api.me()
        _ = try? await api.uploadImage(data: Data([0xFF, 0xD8, 0xFF]))
        let revisions = await recorder.revisions
        XCTAssertTrue(revisions.isEmpty)
    }

    func testLate401FromPreviousAuthenticationRevisionDoesNotNotifyTheNewAccount() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Delayed401Protocol.self]
        let api = APIClient(session: URLSession(configuration: config))
        let recorder = RejectionRecorder()
        api.setUnauthorizedHandler { await recorder.record($0) }
        await api.setAccessToken("fixture-a", revision: 1)
        let arrived = expectation(description: "Old authenticated request arrived")
        var pending: Delayed401Protocol?
        Delayed401Protocol.onRequest = { request in
            XCTAssertEqual(request.request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-a")
            pending = request
            arrived.fulfill()
        }
        let old = Task { _ = try? await api.conversations() }
        await fulfillment(of: [arrived], timeout: 2)
        api.advanceAuthenticationRevision(2, clearToken: true)
        await api.setAccessToken("fixture-b", revision: 2)
        try XCTUnwrap(pending).reject()
        await old.value
        let revisions = await recorder.revisions
        XCTAssertTrue(revisions.isEmpty)
    }

    func testForbiddenAndServerFailureDoNotTriggerAuthenticationRecovery() async {
        let api = client()
        let recorder = RejectionRecorder()
        api.setUnauthorizedHandler { await recorder.record($0) }
        await api.setAccessToken("fixture-access", revision: 3)
        let body = unauthorizedBody()
        for status in [403, 429, 500, 503] {
            StubProtocol.handler = { _ in (status, body) }
            _ = try? await api.conversations()
        }
        let revisions = await recorder.revisions
        XCTAssertTrue(revisions.isEmpty)
    }

    func testAllLoginEntrypointsOmitExpiredAuthorization() async {
        let api = client()
        await api.setAccessToken("expired-test-fixture")
        let error = Data("{\"code\":\"VALIDATION_FAILED\",\"message\":\"测试拒绝\",\"data\":null}".utf8)
        var paths: [String] = []
        StubProtocol.handler = { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            paths.append(request.url!.lastPathComponent)
            return (400, error)
        }
        _ = try? await api.login(email: "fixture", password: "fixture")
        _ = try? await api.refresh(refreshToken: "fixture")
        _ = try? await api.requestSmsCode(phone: "fixture")
        _ = try? await api.smsLogin(phone: "fixture", code: "fixture")
        XCTAssertEqual(paths, ["login", "refresh", "sms-code", "sms-login"])
    }

    func testProtectedRequestsStillCarryBearer() async {
        let api = client()
        await api.setAccessToken("protected-test-fixture")
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer protected-test-fixture")
            return (401, Data("{\"code\":\"AUTH_UNAUTHENTICATED\",\"message\":\"请先登录\",\"data\":null}".utf8))
        }
        do {
            _ = try await api.me()
            XCTFail("Expected unauthorized")
        } catch let error as APIError {
            guard case .unauthorized(let message) = error else { return XCTFail("Wrong error") }
            XCTAssertEqual(message, "请先登录")
        } catch { XCTFail("Unexpected error") }
    }

    func testATSErrorExplainsServerConfigurationRatherThanUserNetwork() async {
        let api = client()
        StubProtocol.handler = { _ in throw URLError(.appTransportSecurityRequiresSecureConnection) }
        do {
            _ = try await api.feed()
            XCTFail("Expected transport failure")
        } catch let error as APIError {
            XCTAssertTrue(error.errorDescription?.contains("系统阻止") == true)
        } catch { XCTFail("Unexpected error") }
    }

    func testFollowAndUnfollowUseTheSamePublicUIDAndDistinctMethods() async throws {
        let api = client()
        var methods: [String] = []
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/users/profile-fixture/follow")
            methods.append(request.httpMethod ?? "")
            return (200, try JSONSerialization.data(withJSONObject: ["code": "OK", "message": "", "data": true]))
        }
        _ = try await api.setFollowing(uid: "profile-fixture", following: true)
        _ = try await api.setFollowing(uid: "profile-fixture", following: false)
        XCTAssertEqual(methods, ["POST", "DELETE"])
    }

    func testSynchronousRevisionFenceRejectsAPreviousTokenSetter() async {
        let api = client()
        api.advanceAuthenticationRevision(2, clearToken: true)
        await api.setAccessToken("obsolete-fixture", revision: 1)

        await assertAuthorization(api, equals: nil)
    }

    func testOldRevisionCannotClearOrReplaceTheNewerToken() async {
        let api = client()
        await api.setAccessToken("new-fixture", revision: 2)
        await api.setAccessToken(nil, revision: 1)
        await api.setAccessToken("old-fixture", revision: 1)
        api.advanceAuthenticationRevision(1, clearToken: true)

        await assertAuthorization(api, equals: "Bearer new-fixture")
    }

    func testSMSRegistrationOmitsEmptyNameAndSendsOnlyTheVisibleSuggestion() async throws {
        let api = client()
        let sample = RegistrationNickname()
        let rejected = Data("{\"code\":\"VALIDATION_FAILED\",\"message\":\"测试拒绝\",\"data\":null}".utf8)
        var names = [String?]()
        StubProtocol.handler = { request in
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
            XCTAssertEqual(request.url?.lastPathComponent, "sms-login")
            XCTAssertEqual(json["phone"] as? String,"13000000000")
            XCTAssertNil(json["password"])
            names.append(json["nickname"] as? String)
            return (400,rejected)
        }
        for name in [nil,"   ",sample.resolved," 小松 "] {
            _ = try? await api.smsLogin(phone:"13000000000",code:"1234",nickname:name)
        }
        XCTAssertEqual(names,[nil,nil,sample.resolved,"小松"])
    }

    func testActivityDraftsOnlyOpenExistingPermittedSlotsWithoutPersonalFallback() async throws {
        let api = client()
        await api.setAccessToken("draft-fixture",revision:8)
        let space = PrivateNotebook.Space(owner:11,school:4)
        let teams = Data(#"""
        {"code":"OK","message":"","data":{"platformRole":"USER","capabilities":[],"teams":[
          {"id":7,"name":"同名组织","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":4,"schoolId":4,"position":"主席","leader":true,"powers":["PUBLISH"],"expiresAt":"2099-07-11T00:00:00+08:00","needsAcceptance":false},
          {"id":8,"name":"同名组织","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":4,"schoolId":4,"position":"签到","leader":false,"powers":["CHECKIN"],"expiresAt":"2099-07-11T00:00:00+08:00","needsAcceptance":false},
          {"id":9,"name":"别校","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":6,"schoolId":6,"position":"组长","leader":true,"powers":["PUBLISH"],"expiresAt":"2099-07-11T00:00:00+08:00","needsAcceptance":false},
          {"id":10,"name":"已撤销","role":"CLUB_LEAD","scopeType":"SCHOOL","scopeId":4,"schoolId":4,"position":"策划","leader":false,"powers":["PUBLISH"],"expiresAt":"2099-07-11T00:00:00+08:00","needsAcceptance":false}
        ]}}
        """#.utf8)
        let profile = Data(#"{"code":"OK","message":"","data":{"canPublish":true,"level":"SCHOOL","allowedScopes":["SCHOOL","COLLEGE","MAJOR"],"maxRewardXp":0,"maxRewardCoins":0}}"#.utf8)
        var requests = [String]()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod,"GET")
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer draft-fixture")
            let url = try XCTUnwrap(request.url)
            if url.path.hasSuffix("/users/me/capabilities") { requests.append("duties"); return (200,teams) }
            XCTAssertTrue(url.path.hasSuffix("/activities/organizer-profile"))
            requests.append(url.query ?? "personal")
            if url.query == "teamId=10" { return (403,Data(#"{"code":"DENIED","message":"无权限"}"#.utf8)) }
            return (200,profile)
        }
        let none = try await api.activityDraftPermits(space:space,candidates:[],expectedRevision:8)
        let wrong = try await api.activityDraftPermits(space:.init(owner:11,school:4,server:URL(string:"https://other.invalid")!),
                                                       candidates:[0],expectedRevision:8)
        XCTAssertTrue(none.isEmpty && wrong.isEmpty && requests.isEmpty)
        let current = try await api.activityDraftPermits(space:space,candidates:[7,8,9,10,11],expectedRevision:8)
        XCTAssertEqual(current.compactMap(\.team?.id),[7])
        XCTAssertEqual(requests,["duties","teamId=7","teamId=10"])
        let personal = try await api.activityDraftPermits(space:space,candidates:[0],expectedRevision:8)
        XCTAssertEqual(personal.count,1)
        XCTAssertNil(personal.first?.team)
        XCTAssertEqual(requests.last,"personal")
        do { _ = try await api.activityDraftPermits(space:space,candidates:[7],expectedRevision:7); XCTFail() }
        catch is CancellationError {}
        XCTAssertEqual(requests.count,4)
    }

    func testAllNineSchoolCreatesSendTheOpeningSchoolOnceOnConflictOrRejection() async throws {
        let api = client()
        let school: Int64 = 7_654_321_012
        await api.setAccessToken("fixture-credential",revision:21)
        let topic = PathwayTopic(id:"cet4",title:"四级",groupName:"学习",value:"",audience:"",timing:"",
            tradeoff:"",reference:"",priority:"",reason:"",steps:[],startYear:1,endYear:4,version:2,
            sourceUrl:nil,rule:nil,plan:nil)
        var poll = CampusDraft(kind:.poll)
        poll.title = "下次活动地点"
        poll.options = ["操场","图书馆"]
        poll.endsAt = "2030-01-01T00:00:00+08:00"
        let actions: [(String,() async throws -> Void)] = [
            ("pathways/cet4/stories", {
                _ = try await api.sharePathwayStory(topic:"cet4",key:UUID(),question:true,studyYear:2,happened:Date(),
                    title:"四级报名",content:"什么时候？",expectedSchoolId:school,expectedRevision:21)
            }),
            ("campus/entries", { _ = try await api.submitCampus(poll,expectedSchoolId:school,expectedRevision:21) }),
            ("market/items", {
                _ = try await api.saveMarketItem(nil,title:"书",description:"教材",category:"教材书籍",condition:"全新",
                    priceCents:100,originalPriceCents:nil,handover:"校内面交",location:"甲校北门",images:[4],
                    requestKey:"market-fixture",expectedSchoolId:school,expectedRevision:21)
            }),
            ("circles", { _ = try await api.saveCircle(nil,name:"摄影",category:"",description:"摄影技术",announcement:"",
                                                        expectedSchoolId:school,expectedRevision:21) }),
            ("groups", { _ = try await api.saveGroup(nil,title:"冬游",about:"",theme:.sky,listed:true,quiet:false,
                                                     requestKey:"chat-fixture",expectedSchoolId:school,expectedRevision:21) }),
            ("activities", { _ = try await api.createActivity(CreateActivityInput(),expectedSchoolId:school,expectedRevision:21) }),
            ("governance/applications", { _ = try await api.applyForRole(.club,organization:"摄影社",statement:"社长",
                                                                        expectedSchoolId:school,expectedRevision:21) }),
            ("pathways/cet4/corrections", { _ = try await api.suggestPathwayCorrection(topic:topic,detail:"学期",
                                                                                      expectedSchoolId:school,expectedRevision:21) }),
            ("market/watches", { _ = try await api.saveMarketWatch(MarketCriteria(text:"教材"),
                                                                   expectedSchoolId:school,expectedRevision:21) })
        ]
        for (status,code) in [(409,"STATE_CONFLICT"),(400,"VALIDATION_FAILED")] {
            let refusal = try JSONSerialization.data(withJSONObject:["code":code,"message":"请核对学校","data":NSNull()])
            for (path,action) in actions {
                var count = 0
                StubProtocol.handler = { request in
                    count += 1
                    XCTAssertEqual(request.httpMethod,"POST")
                    XCTAssertEqual(request.url?.path,"/api/v1/"+path)
                    XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture-credential")
                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with:self.requestBody(request)) as? [String:Any])
                    XCTAssertEqual((body["expectedSchoolId"] as? NSNumber)?.int64Value,school,path)
                    if path == "market/items" { XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),"market-fixture") }
                    if path == "groups" { XCTAssertEqual(body["clientKey"] as? String,"chat-fixture") }
                    return (status,refusal)
                }
                do { try await action(); XCTFail(path) }
                catch APIError.server(let error,_,let http) { XCTAssertEqual(error,code); XCTAssertEqual(http,status) }
                XCTAssertEqual(count,1,path)
            }
        }
    }

    func testMissingOrInvalidCreationSchoolFailsBeforeNetwork() async throws {
        let api = client()
        StubProtocol.handler = { _ in XCTFail("No school, no request"); throw URLError(.cancelled) }
        for school: Int64? in [nil,0,-1] {
            do {
                _ = try await api.saveCircle(nil,name:"新圈",category:"",description:"讨论",announcement:"",expectedSchoolId:school)
                XCTFail()
            } catch is ToolIssue {}
        }
    }

    func testRedirectNeverForwardsCredentialBody() throws {
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        let endpoint = try XCTUnwrap(URL(string:"https://login.example.invalid/api/v1/auth/sms-login"))
        let other = try XCTUnwrap(URL(string:"https://other.example.invalid/api/v1/auth/sms-login"))
        let task = session.dataTask(with:endpoint)
        let hook = FixedAPIEndpoint()
        for status in [301,302,307,308] {
            let response = try XCTUnwrap(HTTPURLResponse(url:endpoint,statusCode:status,httpVersion:nil,headerFields:nil))
            var request = URLRequest(url:other)
            request.httpMethod = "POST"
            request.httpBody = Data("fixture".utf8)
            let completed = expectation(description:"declined redirect")
            hook.urlSession(session,task:task,willPerformHTTPRedirection:response,newRequest:request) { next in
                XCTAssertNil(next)
                completed.fulfill()
            }
            wait(for:[completed],timeout:1)
        }
    }

    func testEditorRequestsCannotUseACredentialSnapshotFromAnotherSchool() async throws {
        let api = client()
        await api.setAccessToken("fixture-credential", revision: 1)
        api.advanceAuthenticationRevision(2,clearToken:false)
        StubProtocol.handler = { _ in
            XCTFail("A stale editor must not send text or photos")
            throw URLError(.cancelled)
        }
        do { _ = try await api.uploadImage(data:Data([1]),purpose:"market",expectedRevision:1); XCTFail() }
        catch is CancellationError {}
        var poll = CampusDraft(kind:.poll,parentId:nil)
        poll.title = "想去哪？"
        poll.options = ["图书馆", "操场"]
        poll.endsAt = "2030-01-01T00:00:00+08:00"
        do { _ = try await api.submitCampus(poll,expectedSchoolId:9,expectedRevision:1); XCTFail() }
        catch is CancellationError {}
        do {
            _ = try await api.sharePathwayStory(topic:"cet4",key:UUID(),question:true,studyYear:1,happened:Date(),
                                                title:"问题",content:"四级报名",expectedSchoolId:9,expectedRevision:1)
            XCTFail()
        } catch is CancellationError {}
        do {
            _ = try await api.saveMarketItem(nil,title:"书",description:"九成新",category:"教材书籍",condition:"几乎全新",
                priceCents:500,originalPriceCents:nil,handover:"校内面交",location:"西门",images:[2],requestKey:"sale",
                expectedSchoolId:9,expectedRevision:1)
            XCTFail()
        } catch is CancellationError {}
    }

    func testDelayedShareCannotPostOrSendWithAnotherAccountsToken() async throws {
        let api = client()
        await api.setAccessToken("first-fixture", revision: 7)
        await api.setAccessToken("second-fixture", revision: 8)
        StubProtocol.handler = { _ in
            XCTFail("A stale share must not be sent")
            throw URLError(.cancelled)
        }
        do { _ = try await api.sharePost(id: 4, expectedRevision: 7); XCTFail() }
        catch is CancellationError {}
        do { _ = try await api.sendMessage(conversationId: 2, content: "card", expectedRevision: 7); XCTFail() }
        catch is CancellationError {}
        do { _ = try await api.groupSend(3, text: "card", clientKey: "key", expectedRevision: 7); XCTFail() }
        catch is CancellationError {}
        api.advanceAuthenticationRevision(9, clearToken: true)
        do { _ = try await api.sharePost(id: 4, expectedRevision: 9); XCTFail() }
        catch is CancellationError {}
    }

    func testShareRetainsIdempotencyKeyOnConfirmedSession() async throws {
        let api = client()
        await api.setAccessToken("current-fixture", revision: 7)
        let result = try successBody(["url": "unipo://post/4", "shareCount": 12] as [String: Any])
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer current-fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "share-press")
            XCTAssertEqual(request.httpMethod, "POST")
            return (200, result)
        }
        let receipt = try await api.sharePost(id: 4, requestKey: "share-press", expectedRevision: 7)
        XCTAssertEqual(receipt.shareCount, 12)
    }

    func testAuthenticatedOperationFencePreservesTokenUntilExplicitClear() async {
        let api = client()
        await api.setAccessToken("current-fixture", revision: 1)
        api.advanceAuthenticationRevision(2, clearToken: false)
        await assertAuthorization(api, equals: "Bearer current-fixture")

        api.advanceAuthenticationRevision(2, clearToken: true)
        await assertAuthorization(api, equals: nil)
    }

    func testCandidateMeUsesOnlyItsExplicitTokenAndDoesNotPublishIt() async {
        let api = client()
        await api.setAccessToken("current-fixture", revision: 2)
        let errorBody = unauthorizedBody()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer candidate-fixture")
            return (401, errorBody)
        }
        _ = try? await api.me(accessToken: "candidate-fixture")

        await assertAuthorization(api, equals: "Bearer current-fixture")
    }

    func testLogoutUsesItsCapturedCredentialsWithoutChangingTheNewerToken() async {
        let api = client()
        await api.setAccessToken("new-fixture", revision: 2)
        let errorBody = unauthorizedBody()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.lastPathComponent, "logout")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer old-fixture")
            let body = try JSONSerialization.jsonObject(with: self.requestBody(request)) as? [String: String]
            XCTAssertEqual(body?["refreshToken"], "old-refresh-fixture")
            return (401, errorBody)
        }
        await api.logout(accessToken: "old-fixture", refreshToken: "old-refresh-fixture")

        await assertAuthorization(api, equals: "Bearer new-fixture")
    }

    func testExplicitAnonymousLogoutCannotFallBackToTheCurrentAccount() async {
        let api = client()
        await api.setAccessToken("new-fixture", revision: 2)
        let errorBody = unauthorizedBody()
        StubProtocol.handler = { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (401, errorBody)
        }
        await api.logout(accessToken: nil, refreshToken: "old-refresh-fixture")

        await assertAuthorization(api, equals: "Bearer new-fixture")
    }

    func testNonSuccessHTTPStatusRejectsAnOtherwiseValidProfileEnvelope() async throws {
        let body = try profileBody()
        for status in [400, 403, 429, 500, 503] {
            let api = client()
            StubProtocol.handler = { _ in (status, body) }
            do {
                _ = try await api.me()
                XCTFail("A non-success HTTP response must not authenticate a user")
            } catch let error as APIError {
                guard case .server(let code, _, let actualStatus) = error else { return XCTFail("Wrong error") }
                XCTAssertEqual(actualStatus, status)
                XCTAssertNotEqual(code, "OK")
            } catch { XCTFail("Unexpected error") }
        }
    }

    func testNonJSONServerFailurePreservesHTTPStatusWithoutDisplayingItsBody() async {
        let api = client()
        StubProtocol.handler = { _ in (503, Data("<html>private-upstream-fixture</html>".utf8)) }
        do {
            _ = try await api.me()
            XCTFail("Expected HTTP failure")
        } catch let error as APIError {
            guard case .server(let code, let message, let status) = error else { return XCTFail("Wrong error") }
            XCTAssertEqual(code, "HTTP_ERROR")
            XCTAssertEqual(status, 503)
            XCTAssertFalse(message.contains("private-upstream-fixture"))
        } catch { XCTFail("Unexpected error") }
    }

    func testNonSuccessUploadStatusRejectsAnOtherwiseValidUploadEnvelope() async throws {
        let body = try successBody(["id": 1, "url": "/api/media/1/content"])
        for status in [403, 413, 500] {
            let api = client()
            StubProtocol.handler = { _ in (status, body) }
            do {
                _ = try await api.uploadImage(data: Data([0xFF, 0xD8, 0xFF]))
                XCTFail("A non-success upload must not produce an image URL")
            } catch let error as APIError {
                guard case .server(let code, _, let actualStatus) = error else { return XCTFail("Wrong error") }
                XCTAssertEqual(actualStatus, status)
                XCTAssertNotEqual(code, "OK")
            } catch { XCTFail("Unexpected error") }
        }
    }

    func testSuccessfulProfileAndUploadResponsesStillDecode() async throws {
        let api = client()
        let profile = try profileBody()
        StubProtocol.handler = { _ in (200, profile) }
        let user = try await api.me()
        XCTAssertEqual(user.publicUid, "fixture-user")

        let upload = try successBody(["id": 1, "url": "/api/media/1/content"])
        StubProtocol.handler = { _ in (201, upload) }
        let uploaded = try await api.uploadImage(data: Data([0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(uploaded.url, "/api/media/1/content")
    }
}
