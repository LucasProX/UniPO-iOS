import Foundation
import XCTest
@testable import UniPOCore

private actor RoomRemote: GroupReading {
    var detail: RoomDetail
    var pages: [CommunityPage<RoomLine>]
    var failure: APIError?
    var cursorRequests = [String]()
    var reads = [Int64]()
    var transientFailure = false
    func loseReceipt() { transientFailure = true }
    var waits = false
    var paused: CheckedContinuation<Void, Never>?
    init(detail: RoomDetail, pages: [CommunityPage<RoomLine>]) {
        self.detail = detail
        self.pages = pages
    }
    func update(_ current: RoomDetail) { detail = current }
    func fail() { failure = .server(code:"GONE",message:"没有权限",status:403) }
    func delay() { waits = true }
    func proceed() { paused?.resume(); paused = nil }
    func waiting() -> Bool { paused != nil }
    func groupThread(_ id: Int64, cursor: String?) async throws -> GroupThreadPage {
        if let failure { throw failure }
        let result = detail
        if waits {
            waits = false
            await withCheckedContinuation { paused = $0 }
        }
        if !result.joined || result.room.id != id {
            return GroupThreadPage(detail:result,items:[],nextCursor:nil,hasMore:false,limit:30)
        }
        cursorRequests.append(cursor ?? "-")
        guard !pages.isEmpty else { throw URLError(.badServerResponse) }
        let p = pages.removeFirst()
        return GroupThreadPage(detail:result,items:p.items,nextCursor:p.nextCursor,hasMore:p.hasMore,limit:p.limit)
    }
    func groupSeen(_ id: Int64, through: Int64?, notice: Int?) async throws {
        guard let through, notice == nil else { throw URLError(.badServerResponse) }
        if let failure { throw failure }
        reads.append(through)
        if transientFailure { transientFailure = false; throw URLError(.networkConnectionLost) }
    }
}

final class CampusGroupTests: XCTestCase {
    static func person(_ role: String = "MEMBER") -> [String:Any] {
        ["id":50,"uid":"student-A","nickname":"晚风","alias":"小安","role":role,
         "joinedAt":"2026-12-21T08:00:00+08:00","acknowledged":false,"version":7]
    }
    static func jsonLine(_ id: Int64 = 7, group: Int64 = 99, file: Bool = false) -> [String:Any] {
        var raw: [String:Any] = ["id":id, "groupId":group, "author":person(), "kind":file ? "FILE" : "TEXT",
          "content":"有新练习", "sizeBytes":0,"replyMissing":false,"mentionsMe":true,
          "reactions":[["emoji":"YES","count":2,"mine":true]],"mine":false,"canRecall":false,
          "canRemove":false,"withdrawn":false,"sentAt":"2026-12-21T09:15:00+08:00"]
        if file { raw["sizeBytes"] = 11; raw["fileName"] = "写作.md"; raw["contentType"] = "text/markdown" }
        return raw
    }
    static func info(_ role: String = "MEMBER", invite: Bool = false, id: Int64 = 99,
                     version: Int = 8, unread: Int = 3) throws -> RoomDetail {
        let room: [String:Any] = ["id":id,"title":"阅读夜校","theme":"CAT","entryMode":invite ? "INVITE" : "APPROVAL",
          "memberCount":14,"role":role,"favorite":true,"quiet":false,"unread":unread,"mentioned":true,
          "noticePending":true,"pendingRequests":0,"updatedAt":"2026-12-21T09:15:00+08:00","version":version,"membershipVersion":7]
        let raw: [String:Any] = ["room":room,"me":person(role),"muteAll":false,"canSend":true,
                                 "transferOffered":false,"pendingReports":0]
        return try JSONDecoder().decode(RoomDetail.self,from:JSONSerialization.data(withJSONObject:raw))
    }
    private func page(_ ids: [Int64], next: String? = nil, group: Int64 = 99) throws -> CommunityPage<RoomLine> {
        let raw = try JSONSerialization.data(withJSONObject:ids.map { Self.jsonLine($0,group:group) })
        return CommunityPage(items:try JSONDecoder().decode([RoomLine].self,from:raw),nextCursor:next,hasMore:next != nil,limit:3)
    }

    func testSignedInAvatarAndSeatBoundaries() throws {
        XCTAssertEqual(MediaURL.localID("/api/media/17/content?size=360"),17)
        XCTAssertEqual(MediaURL.localID("/api/v1/media/99/content"),99)
        for invalid in ["https://other.example/api/media/17/content","/api/media/0/content","/api/media/-2/content",
                        "/api/media/18/content?key=4","/api/media/1/content\n","/api/media/9223372036854775808/content"] {
            XCTAssertNil(MediaURL.localID(invalid))
        }
        let valid = try GroupThreadPage(detail:Self.info(),items:page([9,8]).items,nextCursor:"8",hasMore:true,limit:30)
        XCTAssertNoThrow(try valid.validate(group:99,viewer:50))
        XCTAssertThrowsError(try valid.validate(group:99,viewer:3))
        XCTAssertThrowsError(try valid.validate(group:98,viewer:50))
        let duplicate = try GroupThreadPage(detail:Self.info(),items:page([8,8]).items,nextCursor:nil,hasMore:false,limit:30)
        let backwards = try GroupThreadPage(detail:Self.info(),items:page([8,9]).items,nextCursor:nil,hasMore:false,limit:30)
        let guest = try GroupThreadPage(detail:Self.info("INVITED"),items:page([8]).items,nextCursor:nil,hasMore:false,limit:30)
        let repeated = try GroupThreadPage(detail:Self.info(),items:[],nextCursor:"",hasMore:true,limit:30)
        for row in [duplicate,backwards,guest,repeated] { XCTAssertThrowsError(try row.validate(group:99,viewer:50)) }
    }

    @MainActor func testBackgroundInvalidatesPageAndReadReceipts() async throws {
        let remote = try RoomRemote(detail:Self.info(),pages:[page([7],next:"7"),page([6]),page([11])])
        let timeline = GroupTimeline(id:99,source:remote)
        await timeline.load(as:50)
        XCTAssertEqual(timeline.rows.map(\.id),[7])
        await remote.delay()
        let pending = Task { await timeline.load(more:true) }
        while !(await remote.waiting()) { await Task.yield() }
        timeline.suspend()
        await remote.proceed()
        await pending.value
        XCTAssertTrue(timeline.rows.isEmpty)
        XCTAssertNil(timeline.detail)
        let accepted = await timeline.read(visible:7,foreground:true)
        XCTAssertFalse(accepted)
        await timeline.load(as: 51)
        XCTAssertNotNil(timeline.issue)
        XCTAssertTrue(timeline.rows.isEmpty)
    }

    func testAdmissionAndPrivateGroupCards() throws {
        let joined = try Self.info()
        let pending = try Self.info("APPLIED")
        XCTAssertTrue(joined.joined)
        XCTAssertFalse(joined.canManage)
        XCTAssertFalse(pending.joined)
        XCTAssertNil(pending.room.shareLink)
        XCTAssertNil(try Self.info(invite:true).room.shareLink)
        XCTAssertNil(try Self.info("INVITED").room.shareLink)
        let seat = try XCTUnwrap(joined.me)
        XCTAssertEqual(seat.name,"小安")
        XCTAssertTrue(try Self.info("ADMIN").canManage)
        XCTAssertFalse(RoomRole.admin.mayManage(.admin,sameUser:false))
        XCTAssertFalse(RoomRole.admin.mayManage(.owner,sameUser:false))
        XCTAssertTrue(RoomRole.owner.mayManage(.admin,sameUser:false))
        XCTAssertFalse(RoomRole.member.mayManage(.member,sameUser:false))
        XCTAssertFalse(RoomRole.owner.mayManage(.member,sameUser:true))
        let space = "0011223344556677"
        let card = try XCTUnwrap(CampusCard(target:try XCTUnwrap(joined.room.shareLink),title:joined.room.title,space:space))
        XCTAssertEqual(CampusCard(message:card.message,space:space)?.target,.group(99))
        XCTAssertNil(CampusCard.resolve(card.rawURL + "/accept",space:space))
        XCTAssertNil(CampusLink(url:try XCTUnwrap(URL(string:"unipo://group/99?join=1"))))
        XCTAssertNil(CampusLink(url:try XCTUnwrap(URL(string:"unipo://group/0"))))
        XCTAssertEqual(InboxEntry.merge(direct:[],rooms:[pending.room,joined.room]).map(\.id),["g-99"])
    }

    @MainActor func testMentionPrefixUsesTheMemberAndWholeCharacterBoundaries() async throws {
        var person = Self.person()
        person["alias"] = "同名🍎"
        let first = try JSONDecoder().decode(RoomPerson.self, from: JSONSerialization.data(withJSONObject: person))
        let token = try XCTUnwrap(RoomMentionText(first))
        XCTAssertEqual(token.prefix, "@同名🍎 ")
        XCTAssertEqual(token.uid, "student-A")
        person["id"] = 51; person["uid"] = "student-B"
        let second = try JSONDecoder().decode(RoomPerson.self, from: JSONSerialization.data(withJSONObject: person))
        XCTAssertEqual(RoomMentionText(second)?.prefix, token.prefix)
        XCTAssertNotEqual(RoomMentionText(second), token)
        person["role"] = "INVITED"
        XCTAssertNil(RoomMentionText(try JSONDecoder().decode(RoomPerson.self, from: JSONSerialization.data(withJSONObject: person))))
        let body = "🍎今天见"
        XCTAssertEqual(token.replacingPrefix(in: body, range: NSRange(location: token.length - 1, length: 1), with: ""), body)
        XCTAssertEqual(token.replacingPrefix(in: body, range: NSRange(location: 0, length: token.length + 2), with: "好"), "好今天见")
        XCTAssertNil(token.replacingPrefix(in: body, range: NSRange(location: 0, length: token.length + 1), with: ""))
        XCTAssertNil(token.replacingPrefix(in: body, range: NSRange(location: NSNotFound, length: 0), with: ""))
    }

    @MainActor func testLocatingAnOldReplySpansSparsePagesWithoutAcknowledgingOrChangingSeats() async throws {
        let remote = try RoomRemote(detail:Self.info(), pages:[
            page([90,89],next:"a"),page([],next:"b"),page([21,20],next:"c"),page([5])
        ])
        let timeline = GroupTimeline(id:99,source:remote)
        await timeline.load(as:50)
        let target = await timeline.locate(message:20)
        XCTAssertEqual(target,.found)
        XCTAssertEqual(timeline.rows.map(\.id),[90,89,21,20])
        let cursorRequests = await remote.cursorRequests
        let receipts = await remote.reads
        XCTAssertEqual(cursorRequests,["-","a","b"])
        XCTAssertTrue(receipts.isEmpty)
        let invisible = await timeline.locate(message:45)
        XCTAssertEqual(invisible,.unavailable)
        await remote.delay()
        let pending = Task { await timeline.locate(message:5) }
        while !(await remote.waiting()) { await Task.yield() }
        timeline.suspend()
        await remote.proceed()
        let result = await pending.value
        XCTAssertEqual(result,.interrupted)
        XCTAssertTrue(timeline.rows.isEmpty)
    }

    func testFilesValidateBeforeSending() throws {
        XCTAssertEqual(try RoomFile(name:"练习.MD",data:Data("阅读".utf8)).type,"text/markdown")
        XCTAssertEqual(try RoomFile(name:"阅读.pdf",data:Data("%PDF-1.7\n%%EOF\n".utf8)).type,"application/pdf")
        XCTAssertThrowsError(try RoomFile(name:"../x.txt",data:Data("a".utf8)))
        XCTAssertThrowsError(try RoomFile(name:"a.pdf",data:Data("%PDF-1.7".utf8)))
        XCTAssertThrowsError(try RoomFile(name:"x.txt",data:Data([0,65])))
        XCTAssertThrowsError(try RoomFile(name:"x.txt",data:Data(repeating:65,count:RoomFile.limit + 1)))
        XCTAssertThrowsError(try RoomFile(name:"a.html",data:Data("HTML".utf8)))
        XCTAssertThrowsError(try RoomFile(name:"photo.jpg",data:Data("jpeg".utf8),photo:true))
        let raw = try JSONSerialization.data(withJSONObject: Self.jsonLine(file:true))
        let msg = try JSONDecoder().decode(RoomLine.self,from:raw)
        XCTAssertTrue(msg.attachment)
        XCTAssertEqual(msg.preview,"[文件] 写作.md")
        XCTAssertEqual(msg.mineEmoji,"YES")
    }

    @MainActor func testJoinedWindowRefreshAndExplicitReceipts() async throws {
        let remote = try RoomRemote(detail:Self.info(),pages:[
            page([8,7],next:"a"), page([7,6]), page([9,8],next:"b"), page([6,4])
        ])
        let state = GroupTimeline(id:99,source:remote)
        await state.load()
        await state.load(more:true)
        XCTAssertEqual(state.rows.map(\.id),[8,7,6])
        let old = await state.read(visible:7,foreground:true)
        let hidden = await state.read(visible:8,foreground:false)
        let real = await state.read(visible:8,foreground:true)
        let duplicate = await state.read(visible:8,foreground:true)
        XCTAssertFalse(old || hidden || duplicate)
        XCTAssertTrue(real)
        let reads = await remote.reads
        XCTAssertEqual(reads,[8])
        await state.load()
        XCTAssertEqual(state.rows.map(\.id),[9,8,6,4])
        let requested = await remote.cursorRequests
        XCTAssertEqual(requested,["-","a","-","b"])
        await remote.fail()
        await state.load()
        XCTAssertTrue(state.rows.isEmpty)
        XCTAssertNil(state.detail)
        XCTAssertNotNil(state.issue)
    }

    @MainActor func testReceiptRetryRequiresSameActiveLastLineAndNoRepeatAfterSuccess() async throws {
        let remote = try RoomRemote(detail:Self.info(),pages:[page([10]),page([12])])
        let feed = GroupTimeline(id:99,source:remote)
        await feed.load(as:50)
        let seat = feed.seatEpoch
        await remote.loseReceipt()
        let first = await feed.read(visible:10,foreground:true)
        XCTAssertFalse(first)
        XCTAssertTrue(feed.awaitingRead(10))
        let hidden = await feed.read(visible:10,foreground:false)
        XCTAssertFalse(hidden)
        let retried = await feed.read(visible:10,foreground:true)
        XCTAssertTrue(retried)
        XCTAssertFalse(feed.awaitingRead(10))
        await feed.load()
        XCTAssertEqual(seat,feed.seatEpoch)
        XCTAssertFalse(feed.awaitingRead(10))
        XCTAssertTrue(feed.awaitingRead(12))
        let ids = await remote.reads
        XCTAssertEqual(ids,[10,10])
        await remote.fail()
        let denied = await feed.read(visible:12,foreground:true)
        XCTAssertFalse(denied)
        XCTAssertNil(feed.detail)
        XCTAssertFalse(feed.awaitingRead(12))
        XCTAssertNotEqual(seat,feed.seatEpoch)
    }

    @MainActor func testObsoleteResponseAndOverlappingRefreshCannotRestoreMembership() async throws {
        // The combined endpoint captures a full page even for the request invalidated by reset.
        let remote = try RoomRemote(detail:Self.info(), pages:[page([22]), page([3])])
        let state = GroupTimeline(id:99,source:remote)
        await remote.delay()
        let stale = Task { await state.load() }
        while !(await remote.waiting()) { await Task.yield() }
        state.reset()
        try await remote.update(Self.info("NONE"))
        await state.load()
        await remote.proceed()
        await stale.value
        XCTAssertEqual(state.detail?.room.role,RoomRole.none)
        XCTAssertTrue(state.rows.isEmpty)
        await remote.delay()
        let second = Task { await state.load() }
        while !(await remote.waiting()) { await Task.yield() }
        try await remote.update(Self.info("OWNER"))
        await state.load()
        await remote.proceed()
        await second.value
        XCTAssertEqual(state.rows.map(\.id),[3])
        XCTAssertEqual(state.detail?.canManage,true)
        try await remote.update(Self.info("APPLIED"))
        await state.load()
        XCTAssertTrue(state.rows.isEmpty)
        XCTAssertNil(state.cursor)
    }

    @MainActor func testMisroutedDetailOrMessageFailsClosed() async throws {
        let remote = try RoomRemote(detail:Self.info(id:98), pages:[page([5],group:444)])
        let timeline = GroupTimeline(id:99,source:remote)
        await timeline.load()
        XCTAssertNotNil(timeline.issue)
        XCTAssertNil(timeline.detail)
        try await remote.update(Self.info())
        await timeline.load()
        XCTAssertNotNil(timeline.issue)
        XCTAssertTrue(timeline.rows.isEmpty)
    }

    @MainActor func testFailedSendSurvivesRelaunchAndEditingReplacesOneIntent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let notes = PrivateNotebook(folder:dir)
        let me = PrivateNotebook.Space(owner:50,school:9)
        let info = try Self.info()
        let state = RoomWriting(id:99,store:notes)
        state.open(info,space:me)
        state.edit("晚八点在图书馆")
        let original = state.key
        do {
            _ = try await state.send { _,_,_,_,_,_ in throw URLError(.timedOut) }
            XCTFail("An uncertain send cannot be silently cleared")
        } catch {}
        XCTAssertEqual(state.key,original)
        let restored = RoomWriting(id:99,store:notes)
        restored.open(info,space:me)
        XCTAssertEqual(restored.text,state.text)
        XCTAssertEqual(restored.key,original)
        restored.edit("晚八点在图书馆门口")
        XCTAssertNotEqual(restored.key,original)
        let quote = try XCTUnwrap(page([8]).items.first)
        restored.reply(to:quote)
        let attempt = restored.key
        restored.refreshQuote([])
        XCTAssertNil(restored.quote)
        XCTAssertNotNil(restored.problem)
        XCTAssertNotEqual(restored.key,attempt)
        let sent = try await restored.send { id,text,key,mention,reply,_ in
            XCTAssertEqual(id,99)
            XCTAssertNil(mention)
            XCTAssertNil(reply)
            var row = Self.jsonLine()
            row["clientKey"] = key
            row["mine"] = true
            row["content"] = text
            return try JSONDecoder().decode(RoomLine.self,from:JSONSerialization.data(withJSONObject:row))
        }
        XCTAssertTrue(sent)
        XCTAssertEqual(restored.text,"")
        XCTAssertTrue(try notes.ids(space:me,shelf:.groups).isEmpty)
    }

    @MainActor func testTextEditsDoNotAcknowledgeMissingPieces() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let notes = PrivateNotebook(folder:dir)
        let me = PrivateNotebook.Space(owner:50,school:9)
        let info = try Self.info()
        let state = RoomWriting(id:99,store:notes)
        state.open(info,space:me)
        let file = try RoomFile(name:"说明.md",data:Data("内容".utf8))
        state.edit("先看附件")
        state.attach(file)
        state.reply(to:try XCTUnwrap(page([88]).items.first))
        state.notify(info.me)
        state.flush()
        state.close(purge:false)
        state.open(info,space:me)
        state.edit("先看附件的第二部分")
        state.flush()
        XCTAssertFalse(state.valid)
        XCTAssertEqual(state.missingParts,["附件","引用","提醒的同学"])
        state.attach(file)
        XCTAssertEqual(state.missingParts,["引用","提醒的同学"])
        XCTAssertFalse(state.valid)
        state.acknowledgeRestoration()
        XCTAssertTrue(state.valid)
        state.close(purge:true)
        XCTAssertTrue(state.missingParts.isEmpty)
    }

    @MainActor func testDraftDoesNotIncludeQuotedContentAndSendCannotCrossAnAccountBoundary() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let notes = PrivateNotebook(folder:dir)
        let me = PrivateNotebook.Space(owner:50,school:9)
        let info = try Self.info()
        let state = RoomWriting(id:99,store:notes)
        state.open(info,space:me)
        state.edit("我的笔记")
        state.reply(to:try XCTUnwrap(page([88]).items.first))
        state.notify(info.me)
        state.attach(try RoomFile(name:"notes.txt",data:Data("课堂".utf8)))
        state.flush()
        let saved = try XCTUnwrap(RoomDraft.find(room:99,joinedAt:try XCTUnwrap(info.me?.joinedAt),space:me,in:notes))
        XCTAssertTrue(saved.value.attached)
        XCTAssertEqual(saved.value.reference,88)
        let result = try await state.send { _,_,_,_,_,_ in
            state.close(purge:true)
            return try XCTUnwrap(self.page([22]).items.first)
        }
        XCTAssertFalse(result)
        XCTAssertFalse(state.valid)
        XCTAssertNil(state.quote)
        XCTAssertNil(state.mention)
        XCTAssertNil(state.file)
        XCTAssertTrue(try notes.ids(space:me,shelf:.groups).isEmpty)
    }

    @MainActor func testDraftBoundToServiceUserCampusRoomAndAdmission() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let notes = PrivateNotebook(folder:dir)
        let space = PrivateNotebook.Space(owner:2,school:9)
        let text = RoomDraft(room:8,joinedAt:"then",text:"明天去",clientKey:"hello",attached:false)
        _ = try notes.save(text,space:space,shelf:.groups)
        XCTAssertEqual(try RoomDraft.find(room:8,joinedAt:"then",space:space,in:notes)?.value.retryKey(),"hello")
        XCTAssertNotEqual(RoomDraft(room:8,joinedAt:"then",text:"配图",clientKey:"zip",attached:true).retryKey(),"zip")
        XCTAssertNil(try RoomDraft.find(room:8,joinedAt:"then",space:.init(owner:3,school:9),in:notes))
        XCTAssertNil(try RoomDraft.find(room:8,joinedAt:"then",space:.init(owner:2,school:8),in:notes))
        XCTAssertNil(try RoomDraft.find(room:7,joinedAt:"then",space:space,in:notes))
        XCTAssertNil(try RoomDraft.find(room:8,joinedAt:"new",space:space,in:notes))
        XCTAssertNil(try RoomDraft.find(room:8,joinedAt:"then",space:space,in:notes))
    }
}
