import Foundation
import XCTest
@testable import UniPOCore

@MainActor
final class MessagesStoreTests: XCTestCase {
    @MainActor
    private final class Gate<Input, Output> {
        struct Call {
            let input: Input
            let completion: CheckedContinuation<Output, Error>
        }
        var calls: [Call] = []
        private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

        func invoke(_ input: Input) async throws -> Output {
            try await withCheckedThrowingContinuation { completion in
                calls.append(Call(input: input, completion: completion))
                let ready = waiters.filter { calls.count >= $0.0 }
                waiters.removeAll { calls.count >= $0.0 }
                ready.forEach { $0.1.resume() }
            }
        }
        func wait(_ count: Int = 1) async {
            guard calls.count < count else { return }
            await withCheckedContinuation { waiters.append((count, $0)) }
        }
    }

    @MainActor
    private final class API: MessagesAPI, DirectFileSending, MarketDraftChecking {
        let prices = Gate<(String,Int64,UInt64),ConversationView>()
        func marketDraft(peerUID:String,item:Int64,revision:UInt64) async throws -> ConversationView {
            try await prices.invoke((peerUID,item,revision))
        }
        let receipts = Gate<(Int64,[Int64]),Bool>()
        func confirmDirectRead(conversationId: Int64, ids: [Int64]) async throws -> Bool {
            try await receipts.invoke((conversationId, ids))
        }
        let check = Gate<(Int64,[Int64]),[Int64]>()
        func withdrawnFiles(conversation:Int64, messages:[Int64]) async throws -> [Int64] {
            try await check.invoke((conversation,messages))
        }
        let fileSend = Gate<(Int64,String,String,SourceIntent?,RoomFile,Int64?),MessageView>()
        func sendDirectFile(conversationID:Int64, caption:String, key:String,
                            source:SourceIntent?, file:RoomFile, replyToId:Int64?) async throws -> MessageView {
            try await fileSend.invoke((conversationID,caption,key,source,file,replyToId))
        }
        struct Query {
            let id: Int64
            let cursor: String?
            let afterID: Int64?
        }
        let list = Gate<String?, ConversationPage>()
        let exact = Gate<Int64, ConversationView>()
        let thread = Gate<Query, MessagePage>()
        let send = Gate<(Int64, String, String, SourceIntent?, Int64?), MessageView>()
        var immediateList: ConversationPage?

        func conversationPage(cursor: String?, limit: Int) async throws -> ConversationPage {
            if let immediateList { return immediateList }
            return try await list.invoke(cursor)
        }
        func conversation(id: Int64) async throws -> ConversationView { try await exact.invoke(id) }
        func messagePage(conversationId: Int64, cursor: String?, afterId: Int64?, limit: Int) async throws -> MessagePage {
            try await thread.invoke(Query(id: conversationId, cursor: cursor, afterID: afterId))
        }
        func sendMessage(conversationId: Int64, content: String, clientMessageId: String, source: SourceIntent?, replyToId: Int64?) async throws -> MessageView {
            try await send.invoke((conversationId, content, clientMessageId, source, replyToId))
        }
    }

    private func conversationPage(_ items: [ConversationView], cursor: String? = nil) -> ConversationPage {
        ConversationPage(items: items, nextCursor: cursor, hasMore: cursor != nil, limit: 20)
    }

    private func messagePage(_ items: [MessageView], cursor: String? = nil) -> MessagePage {
        MessagePage(items: items, nextCursor: cursor, hasMore: cursor != nil, limit: 40)
    }

    private func conversation(_ id: Int64) -> ConversationView {
        let peer = AuthorView(id: 10, uid: "fixture-peer", nickname: "同学", avatarUrl: nil, role: "USER",
                              level: 1, levelTitle: nil, school: nil, college: nil, major: nil,
                              grade: nil, online: nil)
        return ConversationView(id: id, peer: peer, lastMessage: "私人消息", unreadCount: 2,
                                lastMessageAt: nil, updatedAt: nil)
    }

    private func sourceRow(_ id: Int64, item: Int64 = 9, image: Int64 = 14, amount: Int = 9500) throws -> MessageView {
        let data = try JSONSerialization.data(withJSONObject:[
            "type":"MARKET","id":item,"title":"图书","priceCents":amount,
            "thumbnailUrl":"/api/media/\(image)/content","itemNote":"备注 \(image)"
        ] as [String:Any])
        let source = try JSONDecoder().decode(MessageSource.self,from:data)
        return MessageView(id:id,conversationId:11,senderId:10,receiverId:1,content:"有空看下吗",read:true,createdAt:nil,source:source)
    }

    private var priceConflict: APIError {
        .server(code:"SOURCE_PRICE_CHANGED",message:"标价有变化",status:409)
    }

    private func productChat(_ cents:Int?, id:Int64 = 11, item:Int64 = 9) -> ConversationView {
        var thread = conversation(id)
        thread.draftSource = MessageSource(type:"MARKET",id:item,title:"台灯",priceCents:cents,circleName:nil,circleId:nil)
        return thread
    }

    func testMarketPriceIsKeptOnDraftReopenAndOnlyASeparateSendSubmitsTheNewPrice() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let api = API(), book = PrivateNotebook(folder:folder)
        let store = MessagesStore(api:api,notebook:book)
        store.synchronize(userID:1,revision:7,recoveryPending:false,school:2)
        store.select(productChat(12900))
        store.draft = "周末能面交吗"
        store.select(nil)
        store.select(productChat(16900))
        XCTAssertEqual(store.draftSource?.priceCents,12900)
        let first = Task { await store.send() }
        await api.send.wait()
        let call = api.send.calls[0]
        XCTAssertEqual(call.input.3?.expectedSourcePriceCents,12900)
        XCTAssertEqual(call.input.3?.revision,7)
        XCTAssertEqual(call.input.3,.market(9))
        call.completion.resume(throwing:priceConflict)
        await api.prices.wait()
        XCTAssertEqual(api.prices.calls[0].input.0,"fixture-peer")
        XCTAssertEqual(api.prices.calls[0].input.1,9)
        XCTAssertEqual(api.prices.calls[0].input.2,7)
        api.prices.calls[0].completion.resume(returning:productChat(16900))
        await first.value
        XCTAssertEqual(store.composerReceipt, 0)
        let review = try XCTUnwrap(store.priceReview)
        XCTAssertEqual(review.previousCents,12900)
        XCTAssertEqual(review.currentCents,16900)
        XCTAssertEqual(store.draftSource?.priceCents,12900)
        XCTAssertFalse(store.canSend)
        await store.send()
        store.resolvePriceReview(review,update:false)
        XCTAssertNil(store.priceReview)
        XCTAssertEqual(store.draft,"周末能面交吗")
        XCTAssertEqual(store.drafts.first?.value.intent,call.input.2)
        XCTAssertEqual(store.draftSource?.priceCents,12900)
        let check = Task { await store.retryMessage(call.input.2) }
        await api.prices.wait(2)
        api.prices.calls[1].completion.resume(returning:productChat(16900))
        await check.value
        let fresh = try XCTUnwrap(store.priceReview)
        store.resolvePriceReview(review,update:true)
        XCTAssertEqual(store.priceReview?.id,fresh.id)
        store.resolvePriceReview(fresh,update:true)
        XCTAssertNil(store.priceReview)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertEqual(api.send.calls.count,1)
        XCTAssertEqual(store.draftSource?.priceCents,16900)
        XCTAssertEqual(store.draft,"周末能面交吗")
        let updated = try XCTUnwrap(store.drafts.first?.value)
        XCTAssertEqual(updated.source?.priceCents,16900)
        XCTAssertNotEqual(updated.intent,call.input.2)
        // A delayed HTTP history row with the old key cannot eat the new draft.
        let history = Task { await store.loadMessages(11) }
        await api.thread.wait()
        let old = MessageView(id:12,conversationId:11,senderId:1,receiverId:10,content:updated.text,
                              read:true,createdAt:nil,clientMessageId:call.input.2,source:productChat(12900).draftSource)
        api.thread.calls[0].completion.resume(returning:messagePage([old]))
        await history.value
        XCTAssertEqual(store.draft,updated.text)
        let send = Task { await store.send() }
        await api.send.wait(2)
        let second = api.send.calls[1]
        XCTAssertEqual(store.composerReceipt, 0)
        XCTAssertEqual(second.input.3?.expectedSourcePriceCents,16900)
        XCTAssertEqual(second.input.2,updated.intent)
        second.completion.resume(returning:MessageView(id:13,conversationId:11,senderId:1,receiverId:10,
            content:updated.text,read:false,createdAt:nil,clientMessageId:updated.intent,source:updated.source))
        await api.list.wait()
        api.list.calls[0].completion.resume(returning:conversationPage([conversation(11)]))
        await send.value
        XCTAssertEqual(store.composerReceipt, 1)
        XCTAssertTrue(store.draft.isEmpty)
        XCTAssertTrue(store.drafts.isEmpty)
    }

    func testFreeListingFileConflictSurvivesForegroundWithoutReplayingARejectedWrite() async throws {
        let api = API(), store = MessagesStore(api:api)
        let file = try RoomFile(name:"尺寸.txt",data:Data("请核对".utf8))
        store.synchronize(userID:1,revision:7,recoveryPending:false,school:2)
        store.select(productChat(0))
        store.attach(file)
        let first = Task { await store.send() }
        await api.fileSend.wait()
        let input = api.fileSend.calls[0].input
        XCTAssertEqual(input.3?.expectedSourcePriceCents,0)
        api.fileSend.calls[0].completion.resume(throwing:priceConflict)
        await api.prices.wait()
        store.suspend()
        XCTAssertNil(store.draftFile)
        store.synchronize(userID:1,revision:7,recoveryPending:false,school:2)
        store.select(productChat(16900))
        XCTAssertEqual(store.draftFile,file)
        XCTAssertEqual(store.draftSource?.priceCents,0)
        XCTAssertTrue(store.pendingMessages.first?.needsPriceReview == true)
        let next = Task { await store.send() }
        await api.prices.wait(2)
        api.prices.calls[0].completion.resume(returning:productChat(200))
        await first.value
        XCTAssertNil(store.priceReview)
        XCTAssertTrue(store.isSending)
        api.prices.calls[1].completion.resume(returning:productChat(16900))
        await next.value
        let review = try XCTUnwrap(store.priceReview)
        XCTAssertEqual(review.currentCents,16900)
        store.resolvePriceReview(review,update:true)
        XCTAssertEqual(store.draftFile,file)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertEqual(api.fileSend.calls.count,1)
        let send = Task { await store.send() }
        await api.fileSend.wait(2)
        let approved = api.fileSend.calls[1]
        XCTAssertNotEqual(approved.input.2,input.2)
        XCTAssertEqual(approved.input.3?.expectedSourcePriceCents,16900)
        XCTAssertEqual(approved.input.4,file)
        approved.completion.resume(throwing:URLError(.timedOut))
        await send.value
        XCTAssertEqual(store.pendingMessages.first?.id,approved.input.2)
        XCTAssertEqual(store.draftFile,file)
        XCTAssertTrue(api.send.calls.isEmpty)
    }

    func testEditingRejectedDraftRetiresOnlyItsBubbleAndAnOldReceiptCannotConsumeTheNewOne() async throws {
        let api = API(), store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:7,recoveryPending:false)
        store.select(productChat(12900))
        store.draft = "晚上可以吗"
        let first = Task { await store.send() }
        await api.send.wait()
        let rejected = api.send.calls[0]
        rejected.completion.resume(throwing:priceConflict)
        await api.prices.wait()
        api.prices.calls[0].completion.resume(returning:productChat(16900))
        await first.value
        let review = try XCTUnwrap(store.priceReview)
        store.resolvePriceReview(review,update:false)
        store.draft = "周六呢"
        XCTAssertTrue(store.pendingMessages.isEmpty)
        await store.retryMessage(rejected.input.2)
        XCTAssertEqual(api.prices.calls.count,1)
        let next = Task { await store.send() }
        await api.send.wait(2)
        let current = api.send.calls[1]
        XCTAssertNotEqual(rejected.input.2,current.input.2)
        XCTAssertEqual(current.input.3?.expectedSourcePriceCents,12900)
        let stale = MessageView(id:14,conversationId:11,senderId:1,receiverId:10,
                                content:rejected.input.1,read:true,createdAt:nil,
                                clientMessageId:rejected.input.2,source:productChat(12900).draftSource)
        current.completion.resume(returning:stale)
        await next.value
        XCTAssertEqual(store.draft,"周六呢")
        XCTAssertEqual(store.pendingMessages.first?.id,current.input.2)
        store.draftSource = nil
        XCTAssertEqual(store.pendingMessages.first?.id,current.input.2)
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testRejectedFileCanBeRecheckedAfterChangingChatsWithoutReplacingAnotherDraft() async throws {
        let api = API(), store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:7,recoveryPending:false)
        store.select(productChat(12900))
        let file = try RoomFile(name:"时间.txt",data:Data("周六".utf8))
        store.attach(file)
        let first = Task { await store.send() }
        await api.fileSend.wait()
        let rejected = api.fileSend.calls[0]
        rejected.completion.resume(throwing:priceConflict)
        await api.prices.wait()
        store.select(conversation(12))
        api.prices.calls[0].completion.resume(returning:productChat(16900))
        await first.value
        XCTAssertNil(store.priceReview)
        XCTAssertNil(store.draftFile)
        store.select(conversation(11))
        store.draft = "问另一件事"
        await store.retryMessage(rejected.input.2)
        XCTAssertEqual(store.draft,"问另一件事")
        XCTAssertNil(store.draftFile)
        XCTAssertEqual(api.prices.calls.count,1)
        store.draft = ""
        let check = Task { await store.retryMessage(rejected.input.2) }
        await api.prices.wait(2)
        api.prices.calls[1].completion.resume(returning:productChat(16900))
        await check.value
        XCTAssertEqual(store.draftFile,file)
        let review = try XCTUnwrap(store.priceReview)
        XCTAssertEqual(review.previousCents,12900)
        store.resolvePriceReview(review,update:true)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertEqual(store.draftFile,file)
        XCTAssertEqual(store.draftSource?.priceCents,16900)
        XCTAssertEqual(api.fileSend.calls.count,1)
    }

    func testMissingOrInvalidMarketPriceRequiresVerifiedThreadPeerAndItemBeforeSending() async throws {
        let api = API(), store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:5,recoveryPending:false)
        store.select(productChat(nil))
        store.draft = "还有吗"
        let foreign = try JSONDecoder().decode(ConversationView.self,from:Data(
            #"{"id":11,"peer":{"id":3,"uid":"invalid","nickname":"同学","role":"USER","level":1},"draftSource":{"type":"MARKET","id":9,"title":"台灯","priceCents":400}}"#.utf8))
        let bad = [foreign,productChat(400,id:12),productChat(400,item:10),productChat(-1),conversation(11)]
        for (index,response) in bad.enumerated() {
            let attempt = Task { await store.send() }
            await api.prices.wait(index+1)
            api.prices.calls[index].completion.resume(returning:response)
            await attempt.value
            XCTAssertNil(store.priceReview)
            XCTAssertNil(store.draftSource?.priceCents)
            XCTAssertFalse(store.isSending)
        }
        let attempt = Task { await store.send() }
        await api.prices.wait(bad.count+1)
        store.synchronize(userID:2,revision:6,recoveryPending:false)
        store.select(productChat(500))
        store.draft = "其他账号"
        api.prices.calls[bad.count].completion.resume(returning:productChat(600))
        await attempt.value
        XCTAssertEqual(store.draft,"其他账号")
        XCTAssertEqual(store.draftSource?.priceCents,500)
        XCTAssertNil(store.priceReview)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertTrue(api.send.calls.isEmpty)
    }

    func testProductReturnUpdatesOnlyLiveDecorationWithoutChangingReceiptsDraftsOrPrices() async throws {
        let api = API(), store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:1,recoveryPending:false)
        store.select(conversation(11))
        let original = try sourceRow(27), second = try sourceRow(28,amount:7800), unrelated = try sourceRow(29,item:8)
        let load = Task { await store.loadMessages(11) }
        await api.thread.wait()
        api.thread.calls[0].completion.resume(returning:messagePage([original,second,unrelated],cursor:"older"))
        await load.value
        store.draft = "我今晚过去"
        store.draftSource = second.source
        let revision = store.scrollToBottomRevision
        let read = Gate<(Int64,Int64),[MessageView]>()
        let recheck = Task { await store.refreshMarketSource(9,conversation:11) { try await read.invoke(($0,$1)) } }
        await read.wait()
        XCTAssertEqual(read.calls[0].input.0,11)
        XCTAssertEqual(read.calls[0].input.1,28)
        XCTAssertNil(store.messages[0].source?.thumbnailUrl)
        XCTAssertNil(store.draftSource?.itemNote)
        let fresh = try sourceRow(28,image:19,amount:6300)
        read.calls[0].completion.resume(returning:[fresh])
        await recheck.value
        XCTAssertEqual(store.messages[0].source?.thumbnailUrl,fresh.source?.thumbnailUrl)
        XCTAssertEqual(store.messages[1].source?.itemNote,fresh.source?.itemNote)
        XCTAssertEqual(store.messages.map(\.source?.priceCents),[9500,7800,9500])
        XCTAssertEqual(store.messages[2],unrelated)
        XCTAssertEqual(store.draftSource?.priceCents,7800)
        XCTAssertEqual(store.draft,"我今晚过去")
        XCTAssertEqual(store.scrollToBottomRevision,revision)
        XCTAssertTrue(store.hasOlderMessages)
        XCTAssertTrue(api.receipts.calls.isEmpty)
    }

    func testDeniedProductVisualsStayHiddenAcrossStaleHistoryAndOutOfOrderRechecks() async throws {
        let api = API(), store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:1,recoveryPending:false)
        store.select(conversation(11))
        let old = try sourceRow(27), prior = try sourceRow(26), separate = try sourceRow(25,item:88)
        let load = Task { await store.loadMessages(11) }
        await api.thread.wait()
        api.thread.calls[0].completion.resume(returning:messagePage([old],cursor:"older"))
        await load.value
        let history = Task { await store.loadOlderMessages() }
        await api.thread.wait(2)
        let read = Gate<(Int64,Int64),[MessageView]>()
        let first = Task { await store.refreshMarketSource(9,conversation:11) { try await read.invoke(($0,$1)) } }
        await read.wait()
        await store.refreshMarketSource(9,conversation:11) { _,_ in throw URLError(.timedOut) }
        read.calls[0].completion.resume(returning:[old])
        api.thread.calls[1].completion.resume(returning:messagePage([separate,prior,old]))
        await first.value
        await history.value
        XCTAssertEqual(store.messages.map(\.id),[25,26,27])
        XCTAssertEqual(store.messages.first,separate)
        XCTAssertTrue(store.messages.dropFirst().allSatisfy { $0.source == old.source?.snapshot })
        let mismatch = try sourceRow(27,item:88)
        await store.refreshMarketSource(9,conversation:11) { _,_ in [mismatch] }
        XCTAssertNil(store.messages[2].source?.thumbnailUrl)
        let delayed = Task { await store.refreshMarketSource(9,conversation:11) { try await read.invoke(($0,$1)) } }
        await read.wait(2)
        store.select(conversation(12))
        read.calls[1].completion.resume(throwing:APIError.server(code:"DENIED",message:"已失效",status:403))
        await delayed.value
        XCTAssertEqual(store.selected?.id,12)
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testVisibleReceiptsIgnoreOthersAndNeverMoveHistoryOrRevertRead() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        let old = MessageView(id: 4, conversationId: 11, senderId: 10, receiverId: 1, content: "未看", read: false, createdAt: nil)
        let visible = MessageView(id: 5, conversationId: 11, senderId: 10, receiverId: 1, content: "可见", read: false, createdAt: nil)
        let sent = MessageView(id: 6, conversationId: 11, senderId: 1, receiverId: 10, content: "我发的", read: false, createdAt: nil)
        let load = Task { await store.loadMessages(11) }
        await api.thread.wait()
        api.thread.calls[0].completion.resume(returning: messagePage([sent, visible, old], cursor: "older"))
        await load.value
        let revision = store.scrollToBottomRevision
        XCTAssertTrue(api.receipts.calls.isEmpty)
        await store.confirmVisible(conversationID: 13, ids: [4,5])
        XCTAssertTrue(api.receipts.calls.isEmpty)
        let acknowledge = Task { await store.confirmVisible(conversationID: 11, ids: [5,6,77]) }
        await api.receipts.wait()
        XCTAssertEqual(api.receipts.calls.first?.input.0, 11)
        XCTAssertEqual(api.receipts.calls.first?.input.1, [5])
        api.receipts.calls[0].completion.resume(returning: true)
        _ = await acknowledge.value
        XCTAssertEqual(store.messages.map(\.read), [false,true,false])
        await store.confirmVisible(conversationID: 11, ids: [5])
        XCTAssertEqual(api.receipts.calls.count, 1)
        let status = Task { await store.refreshReceipts() }
        await api.thread.wait(2)
        var seen = sent
        seen.read = true
        let foreign = MessageView(id: 4, conversationId: 19, senderId: 10, receiverId: 1, content: "其他", read: true, createdAt: nil)
        api.thread.calls[1].completion.resume(returning: messagePage([seen,visible,foreign]))
        await status.value
        XCTAssertEqual(store.messages.map(\.read), [false,true,true])
        XCTAssertEqual(store.scrollToBottomRevision, revision)
        XCTAssertTrue(store.hasOlderMessages)

        let pending = Task { await store.confirmVisible(conversationID: 11, ids: [4]) }
        await api.receipts.wait(2)
        store.select(conversation(12))
        api.receipts.calls[1].completion.resume(returning: true)
        let updated = await pending.value
        XCTAssertFalse(updated)
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testQuotePersistsOnlyIDAndSurvivesRestorationForSameAccount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let api = API()
        let store = MessagesStore(api:api,notebook:PrivateNotebook(folder:root))
        store.synchronize(userID:1,revision:1,recoveryPending:false,school:7)
        store.select(conversation(11))
        let target = MessageView(id:50,conversationId:11,senderId:10,receiverId:1,content:"不复制此内容",read:true,createdAt:nil,
                                 attachment:DirectFile(kind:"FILE",name:"只给你.txt",contentType:"text/plain",sizeBytes:20))
        let outside = MessageView(id:51,conversationId:12,senderId:10,receiverId:1,content:"不可见",read:true,createdAt:nil)
        store.draftSource = MessageSource(type:"MARKET",id:4,title:"镜头",priceCents:1000,circleName:nil,circleId:nil)
        store.quote(outside)
        XCTAssertNil(store.replyToId)
        store.quote(target)
        XCTAssertFalse(target.replyPreview.contains("只给你"))
        store.draft = "周日去拿"
        store.flushDraft()
        let value = try XCTUnwrap(store.drafts.first?.value)
        XCTAssertEqual(value.replyToId,50)
        let text = String(decoding:try JSONEncoder().encode(value),as:UTF8.self)
        XCTAssertFalse(text.contains("不复制此内容"))
        XCTAssertFalse(text.contains("只给你"))
        store.select(conversation(12))
        XCTAssertNil(store.replyToId)
        store.select(conversation(11))
        XCTAssertEqual(store.replyToId,50)
        store.synchronize(userID:nil,revision:2,recoveryPending:true,school:7)
        XCTAssertNil(store.replyToId)
        store.synchronize(userID:1,revision:3,recoveryPending:false,school:7)
        store.select(conversation(11))
        XCTAssertEqual(store.replyToId,50)
        store.quote(nil)
        XCTAssertEqual(store.draftSource?.intent,.market(4))
        store.quote(target)
        store.synchronize(userID:2,revision:4,recoveryPending:false,school:7)
        XCTAssertNil(store.replyToId)
    }

    func testOpeningAnItemDoesNotSilentlyResumeAReplyToAnotherMessage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MessagesStore(api: API(), notebook: PrivateNotebook(folder: root))
        store.synchronize(userID: 1, revision: 1, recoveryPending: false, school: 7)
        let thread = conversation(11)
        store.select(thread)
        let item = MessageSource(type: "MARKET", id: 4, title: "镜头", priceCents: 1000, circleName: nil, circleId: nil)
        store.draftSource = item
        store.quote(MessageView(id: 75, conversationId: 11, senderId: 10, receiverId: 1,
                                content: "活动取消", read: true, createdAt: nil))
        store.draft = "周日还有活动吗？"
        store.flushDraft()
        let reply = try XCTUnwrap(store.drafts.first)
        XCTAssertTrue(reply.value.belongs(to: thread))
        XCTAssertFalse(reply.value.belongs(to: conversation(12)))
        XCTAssertNil(reply.value.visibleSource)
        store.openDraft(source: item)
        XCTAssertNil(store.replyToId)
        XCTAssertEqual(store.draft, "")
        XCTAssertEqual(store.draftSource?.intent, .market(4))
        store.openDraft(source: nil, id: reply.id)
        XCTAssertEqual(store.replyToId, 75)
        XCTAssertEqual(store.draft, "周日还有活动吗？")
        store.quote(nil)
        XCTAssertEqual(store.draftSource?.intent, .market(4))
    }

    func testQuotedSendRetryRejectsUnlinkedReceiptAndSkipsOtherSource() async throws {
        let api = API()
        let store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:1,recoveryPending:false)
        store.select(conversation(11))
        store.draftSource = MessageSource(type:"MARKET",id:4,title:"镜头",priceCents:1000,circleName:nil,circleId:nil)
        let file = MessageSource(type:"RESOURCE",id:4,title:"摄影计划",priceCents:nil,circleName:"摄影",circleId:9)
        let target = MessageView(id:50,conversationId:11,senderId:10,receiverId:1,content:"周日带过来",
                                 read:true,createdAt:nil,source:file)
        XCTAssertEqual(target.inlineInquiry?.intent, file.intent)
        store.quote(target)
        store.draft = "好"
        let first = Task { await store.send() }
        await api.send.wait()
        let input = api.send.calls[0].input
        XCTAssertEqual(input.4,50)
        XCTAssertNil(input.3)
        let missing = MessageView(id:57,conversationId:11,senderId:1,receiverId:10,content:"好",read:false,
                                  createdAt:nil,clientMessageId:input.2)
        api.send.calls[0].completion.resume(returning:missing)
        await first.value
        XCTAssertEqual(store.draft,"好")
        XCTAssertEqual(store.pendingMessages.first?.replyToId,50)
        let retry = Task { await store.send() }
        await api.send.wait(2)
        XCTAssertEqual(api.send.calls[1].input.2,input.2)
        let receipt = MessageView(id:57,conversationId:11,senderId:1,receiverId:10,content:"好",read:false,
                                  createdAt:nil,clientMessageId:input.2,source:file,replyToId:50)
        api.send.calls[1].completion.resume(returning:receipt)
        await api.list.wait()
        api.list.calls[0].completion.resume(returning:conversationPage([conversation(11)]))
        await retry.value
        XCTAssertEqual(store.messages.last?.replyToId,50)
        XCTAssertEqual(store.messages.last?.source?.intent, file.intent)
        XCTAssertNil(store.messages.last?.inlineInquiry)
        XCTAssertNil(store.replyToId)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertTrue(store.draft.isEmpty)
    }

    func testQuotedFileKeepsLinkOnWithdrawal() async throws {
        let api = API()
        let store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:1,recoveryPending:false)
        store.select(conversation(11))
        store.draftSource = productChat(12900).draftSource
        store.quote(MessageView(id:31,conversationId:11,senderId:10,receiverId:1,content:"哪份？",read:true,createdAt:nil))
        let file = try RoomFile(name:"资料.txt",data:Data("这里".utf8))
        store.attach(file)
        let first = Task { await store.send() }
        await api.fileSend.wait()
        let input = api.fileSend.calls[0].input
        XCTAssertNil(input.3)
        XCTAssertEqual(input.5,31)
        let row = MessageView(id:39,conversationId:11,senderId:1,receiverId:10,content:"",read:false,
                              createdAt:nil,clientMessageId:input.2,
                              attachment:DirectFile(kind:"FILE",name:file.name,contentType:file.type,sizeBytes:file.data.count),replyToId:31)
        api.fileSend.calls[0].completion.resume(returning:row)
        await api.list.wait()
        api.list.calls[0].completion.resume(returning:conversationPage([conversation(11)]))
        await first.value
        XCTAssertNil(store.replyToId)
        XCTAssertTrue(store.messages[0].acceptsReply)
        let removed = store.messages[0].recalled
        XCTAssertEqual(removed.replyToId,31)
        XCTAssertFalse(removed.acceptsReply)
        store.quote(removed)
        XCTAssertNil(store.replyToId)
    }

    func testPrivateFilePreservesItsOriginAndRetryKeyAndCanBeRemoved() async throws {
        let api = API()
        let store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:1,recoveryPending:false)
        store.select(conversation(11))
        let source = MessageSource(type:"MARKET",id:42,title:"相机",priceCents:9000,circleName:nil,circleId:nil)
        store.draftSource = source
        let file = try RoomFile(name:"说明.txt",data:Data("镜头".utf8))
        store.attach(file)
        XCTAssertTrue(store.canSend)
        let first = Task { await store.send() }
        await api.fileSend.wait()
        XCTAssertFalse(store.canSend)
        XCTAssertTrue(api.send.calls.isEmpty)
        let input = api.fileSend.calls[0].input
        XCTAssertEqual(input.0,11)
        XCTAssertEqual(input.1,"")
        XCTAssertEqual(input.3,.market(42))
        XCTAssertEqual(input.4,file)
        api.fileSend.calls[0].completion.resume(throwing:URLError(.timedOut))
        await first.value
        XCTAssertEqual(store.pendingMessages.first?.file,file)
        let retry = Task { await store.send() }
        await api.fileSend.wait(2)
        XCTAssertEqual(api.fileSend.calls[1].input.2,input.2)
        let item = DirectFile(kind:"FILE",name:file.name,contentType:file.type,sizeBytes:file.data.count)
        let row = MessageView(id:37,conversationId:11,senderId:1,receiverId:10,content:"",read:false,createdAt:nil,
                              clientMessageId:input.2,source:source,attachment:item)
        api.fileSend.calls[1].completion.resume(returning:row)
        await api.list.wait()
        api.list.calls[0].completion.resume(returning:conversationPage([conversation(11)]))
        await retry.value
        XCTAssertNil(store.draftFile)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertEqual(row.excerpt,"[文件] 说明.txt")
        XCTAssertEqual(row.attachmentPath,"messages/conversations/11/messages/37/attachment")
        store.recordWithdrawal(conversation:55,message:37)
        XCTAssertTrue(store.messages[0].attachment?.available == true)
        store.recordWithdrawal(conversation:11,message:37)
        XCTAssertEqual(store.messages[0].excerpt,"[附件已收回]")
        XCTAssertEqual(store.messages[0].source?.intent,.market(42))
        XCTAssertNil(store.messages[0].attachment?.name)
    }

    func testRecheckedFilesAreScopedBatchedAndCannotReviveAfterAnOutOfOrderRefresh() async throws {
        let api = API(), file = DirectFile(kind:"FILE",name:"课程.txt",contentType:"text/plain",sizeBytes:44)
        let store = MessagesStore(api:api)
        store.synchronize(userID:1,revision:1,recoveryPending:false)
        store.select(conversation(35))
        let items: [MessageView] = (1...203).map { number in
            MessageView(id:Int64(number),conversationId:35,senderId:10,receiverId:1,content:"说明",read:false,
                        createdAt:nil,attachment:file)
        }
        let loading = Task { await store.loadMessages(35) }
        await api.thread.wait()
        store.recordWithdrawal(conversation:35,message:15)
        api.thread.calls[0].completion.resume(returning:messagePage(items))
        await loading.value
        XCTAssertTrue(store.messages[14].attachment?.removed == true)
        let position = store.scrollToBottomRevision
        let recheck = Task { await store.refreshAttachments() }
        await api.check.wait()
        XCTAssertEqual(api.check.calls[0].input.0,35)
        XCTAssertEqual(api.check.calls[0].input.1.count,200)
        api.check.calls[0].completion.resume(returning:[14,33,2,999])
        await api.check.wait(2)
        XCTAssertEqual(api.check.calls[1].input.1,[2,1])
        api.check.calls[1].completion.resume(returning:[1])
        await recheck.value
        XCTAssertEqual(store.messages.filter { $0.attachment?.removed == true }.map(\.id),[1,14,15,33])
        XCTAssertEqual(store.messages[0].excerpt,"[附件已收回] 说明")
        XCTAssertEqual(store.scrollToBottomRevision,position)
        let stale = Task { await store.synchronizeMessages() }
        await api.thread.wait(2)
        XCTAssertEqual(api.thread.calls[1].input.afterID,203)
        api.thread.calls[1].completion.resume(returning:messagePage([items[0],items[32]]))
        await stale.value
        XCTAssertTrue(store.messages[0].attachment?.removed == true)
        XCTAssertTrue(store.messages[32].attachment?.removed == true)
        let changed = Task { await store.refreshAttachments() }
        await api.check.wait(3)
        store.select(conversation(36))
        api.check.calls[2].completion.resume(throwing:APIError.unauthorized("已切换用户"))
        await changed.value
        XCTAssertNil(store.messageError)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertEqual(store.selected?.id,36)
    }

    func testNoFileInDurableDraftAndNoImplicitTextOnlyFallback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let api = API()
        let book = PrivateNotebook(folder:root)
        let store = MessagesStore(api:api,notebook:book)
        store.synchronize(userID:1,revision:1,recoveryPending:false,school:1)
        store.select(conversation(11))
        store.draft = "请看附件"
        store.attach(try RoomFile(name:"只在内存.md",data:Data("不要持久化字节".utf8)))
        store.flushDraft()
        let saved = try XCTUnwrap(store.drafts.first?.value)
        XCTAssertEqual(saved.hadAttachment,true)
        let data = try JSONEncoder().encode(saved)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("只在内存"))
        store.select(nil)
        store.select(conversation(11))
        XCTAssertEqual(store.draft,"请看附件")
        XCTAssertNil(store.draftFile)
        XCTAssertFalse(store.canSend)
        await store.send()
        XCTAssertTrue(api.send.calls.isEmpty)
        store.attach(nil)
        store.flushDraft()
        XCTAssertTrue(store.canSend)
        XCTAssertNotEqual(store.drafts.first?.value.intent,saved.intent)
        store.attach(try RoomFile(name:"另一份.md",data:Data("本人可见".utf8)))
        store.synchronize(userID:2,revision:2,recoveryPending:false,school:1)
        XCTAssertNil(store.draftFile)
        XCTAssertEqual(store.draft,"")
    }

    func testFileDescriptorsHandleOlderMessagesAndRejectInvalidMetadata() throws {
        let old = Data(#"{"id":10,"conversationId":3,"senderId":1,"receiverId":2,"content":"原消息"}"#.utf8)
        let text = try JSONDecoder().decode(MessageView.self,from:old)
        XCTAssertNil(text.attachment)
        XCTAssertEqual(text.excerpt,"原消息")
        let gone = try JSONDecoder().decode(DirectFile.self,from:Data(#"{"kind":"REMOVED"}"#.utf8))
        XCTAssertFalse(gone.available)
        XCTAssertFalse(DirectFile(kind:"IMAGE",name:"Photo.jpg",contentType:"text/plain",sizeBytes:50).available)
        XCTAssertFalse(DirectFile(kind:"FILE",name:"../其他.pdf",contentType:"application/pdf",sizeBytes:32).available)
        XCTAssertFalse(DirectFile(kind:"FILE",name:"过大.pdf",contentType:"application/pdf",sizeBytes:RoomFile.limit+1).available)
    }

    func testResourceDraftDoesNotSendOrReuseSameNumberTopicOrOtherFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let api = API(), store = MessagesStore(api:api,notebook:PrivateNotebook(folder:root))
        store.synchronize(userID:1,revision:7,recoveryPending:false,school:3)
        store.select(conversation(11))
        let topic = MessageSource(type:"CIRCLE",id:42,title:"复习",priceCents:nil,circleName:"互助",circleId:4)
        let file = MessageSource(type:"RESOURCE",id:42,title:"复习",priceCents:nil,circleName:"互助",circleId:4)
        let other = MessageSource(type:"RESOURCE",id:43,title:"复习",priceCents:nil,circleName:"互助",circleId:4)
        store.openDraft(source:topic)
        store.draft = "话题讨论"
        store.openDraft(source:file)
        XCTAssertEqual(store.draft,"")
        XCTAssertFalse(store.canSend)
        XCTAssertNil(store.draftFile)
        store.draft = "想请教第三章"
        store.openDraft(source:other)
        XCTAssertEqual(store.draft,"")
        store.draft = "另一份资料"
        store.openDraft(source:file)
        XCTAssertEqual(store.draft,"想请教第三章")
        XCTAssertEqual(store.draftSource?.resourceLink,.resource(4,42))
        XCTAssertTrue(api.send.calls.isEmpty)
        XCTAssertTrue(api.fileSend.calls.isEmpty)
        let submit = Task { await store.send() }
        await api.send.wait()
        let call = api.send.calls[0]
        XCTAssertEqual(call.input.1,"想请教第三章")
        XCTAssertEqual(call.input.3,.resource(42))
        call.completion.resume(throwing:APIError.server(code:"INPUT",message:"暂不支持",status:400))
        await submit.value
        XCTAssertEqual(api.send.calls.count,1)
        XCTAssertEqual(store.draftSource?.intent,.resource(42))
        XCTAssertEqual(store.draft,"想请教第三章")
        XCTAssertTrue(api.fileSend.calls.isEmpty)
    }

    func testDurableDraftsSplitByOriginOwnerSchoolAndService() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = PrivateNotebook(folder: root)
        let api = API()
        let store = MessagesStore(api:api, notebook:book)
        let school = PrivateNotebook.Space(owner:1,school:3)
        store.synchronize(userID:1,revision:7,recoveryPending:false,school:3)
        let market = MessageSource(type:"MARKET",id:42,title:"相机",priceCents:9000,circleName:nil,circleId:nil)
        let post = MessageSource(type:"POST",id:42,title:"借相机",priceCents:nil,circleName:nil,circleId:nil)
        store.select(conversation(11))
        store.openDraft(source:market)
        store.draft = "还有快门线吗"
        store.openDraft(source:post)
        XCTAssertEqual(store.draft,"")
        store.draft = "明天下午可以借给你"
        store.select(nil)
        let rows = try DialogDraft.list(school,in:book)
        XCTAssertEqual(rows.count,2)
        for space in [PrivateNotebook.Space(owner:2,school:3),.init(owner:1,school:7),
                      .init(owner:1,school:3,server:URL(string:"https://other.example/api/v1")!)] {
            XCTAssertTrue(try DialogDraft.list(space,in:book).isEmpty)
        }
        let restored = MessagesStore(api:api,notebook:book)
        restored.synchronize(userID:1,revision:8,recoveryPending:false,school:3)
        restored.select(conversation(11))
        restored.openDraft(source:market)
        XCTAssertEqual(restored.draft,"还有快门线吗")
        let request = Task { await restored.send() }
        await api.send.wait()
        let first = api.send.calls[0]
        first.completion.resume(throwing:URLError(.timedOut))
        await request.value
        let restart = MessagesStore(api:api,notebook:book)
        restart.synchronize(userID:1,revision:9,recoveryPending:false,school:3)
        restart.select(conversation(11))
        restart.openDraft(source:market)
        let retry = Task { await restart.send() }
        await api.send.wait(2)
        let second = api.send.calls[1]
        XCTAssertEqual(first.input.2,second.input.2)
        XCTAssertEqual(second.input.3, .market(42))
        second.completion.resume(returning:message(51))
        await api.list.wait()
        api.list.calls[0].completion.resume(returning:conversationPage([conversation(11)]))
        await retry.value
        XCTAssertTrue(restart.draft.isEmpty)
        let kept = try DialogDraft.list(school,in:book)
        XCTAssertEqual(kept.map(\.value.text),["明天下午可以借给你"])
        try book.eraseAccount(owner:1)
        XCTAssertTrue(try DialogDraft.list(school,in:book).isEmpty)
    }

    func testPrivateNotebookRejectsStaleAndCrossOwnerWrites() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:url) }
        let book = PrivateNotebook(folder:url)
        let scope = PrivateNotebook.Space(owner:2,school:1)
        let other = PrivateNotebook.Space(owner:3,school:1)
        let a = try book.save("A",space:scope,shelf:.tools)
        XCTAssertThrowsError(try book.save("B",space:other,shelf:.tools,previous:a))
        let b = try book.save("B",space:scope,shelf:.tools,previous:a)
        XCTAssertThrowsError(try book.remove(a,space:scope,shelf:.tools))
        try book.remove(b,space:scope,shelf:.tools)
        XCTAssertThrowsError(try book.save("C",space:scope,shelf:.tools,previous:b))
        XCTAssertThrowsError(try book.save("Guest",space:.init(owner:0),shelf:.messages))
    }

    private func message(_ id: Int64, conversationID: Int64 = 11) -> MessageView {
        MessageView(id: id, conversationId: conversationID, senderId: 1, receiverId: 10,
                    content: "私人正文", read: false, createdAt: nil)
    }

    private func load(_ store: MessagesStore, api: API) async {
        let list = Task { await store.loadConversations(initialConversationID: 11) }
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)]))
        await list.value
        let thread = Task { await store.loadMessages(11) }
        await api.thread.wait()
        api.thread.calls[0].completion.resume(returning: messagePage([message(1)]))
        await thread.value
    }

    func testBlockingBehindProfileRejectsLateListAndDirectHistory() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 6, recoveryPending: false)
        await load(store, api: api)
        store.draft = "未发文字"
        store.removeUnavailablePeer("unrelated-peer")
        XCTAssertEqual(store.selected?.id, 11)
        XCTAssertEqual(store.draft, "未发文字")
        let staleList = Task { await store.loadConversations() }
        let staleThread = Task { await store.synchronizeMessages() }
        await api.list.wait(2)
        await api.thread.wait(2)
        store.removeUnavailablePeer("fixture-peer")
        XCTAssertNil(store.selected)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertTrue(store.draft.isEmpty)
        api.list.calls[1].completion.resume(returning: conversationPage([conversation(11)]))
        api.thread.calls[1].completion.resume(returning: messagePage([message(2)]))
        await staleList.value
        await staleThread.value
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertFalse(store.isLoading)
        XCTAssertFalse(store.isSyncing)
    }

    func testConversationPermissionLossClosesThreadButTemporaryOutagePreservesDraft() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 6, recoveryPending: false)
        await load(store, api: api)
        store.draft = "还在输入"
        let outage = Task { await store.synchronizeMessages() }
        await api.thread.wait(2)
        api.thread.calls[1].completion.resume(throwing: URLError(.notConnectedToInternet))
        await outage.value
        XCTAssertEqual(store.draft, "还在输入")
        XCTAssertEqual(store.selected?.id, 11)
        let denied = Task { await store.synchronizeMessages() }
        await api.thread.wait(3)
        api.thread.calls[2].completion.resume(throwing: APIError.server(code: "FORBIDDEN", message: "", status: 403))
        await denied.value
        XCTAssertNil(store.selected)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertNotNil(store.conversationError)
    }

    func testLateReceiptDenialCannotCloseAnotherThread() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 6, recoveryPending: false)
        await load(store, api: api)
        let denial = APIError.server(code: "NOT_FOUND", message: "", status: 404)
        let stale = Task { await store.refreshReceipts() }
        await api.thread.wait(2)
        store.select(conversation(12))
        store.draft = "另一段对话"
        api.thread.calls[1].completion.resume(throwing: denial)
        await stale.value
        XCTAssertEqual(store.selected?.id, 12)
        XCTAssertEqual(store.draft, "另一段对话")
        let current = Task { await store.loadMessages(12) }
        await api.thread.wait(3)
        api.thread.calls[2].completion.resume(returning: messagePage([message(9, conversationID: 12)]))
        await current.value
        let revoked = Task { await store.refreshReceipts() }
        await api.thread.wait(4)
        api.thread.calls[3].completion.resume(throwing: denial)
        await revoked.value
        XCTAssertNil(store.selected)
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testUnknownIdentityHidesPrivateDataAndSameOwnerRecoversOnlyTheUnsentDraft() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        await load(store, api: api)
        store.draft = "只属于 A 的草稿"

        store.synchronize(userID: nil, revision: 2, recoveryPending: true)
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertNil(store.selected)
        XCTAssertEqual(store.draft, "")
        await store.send()
        await store.loadConversations()
        XCTAssertTrue(api.send.calls.isEmpty)
        XCTAssertEqual(api.list.calls.count, 1)

        // A network failure keeps recovery pending without exposing the suspended draft.
        store.synchronize(userID: nil, revision: 2, recoveryPending: true)
        XCTAssertEqual(store.draft, "")
        store.synchronize(userID: 1, revision: 3, recoveryPending: false)
        XCTAssertEqual(store.draft, "只属于 A 的草稿")
        XCTAssertTrue(store.messages.isEmpty)
        let retry = Task { await store.loadConversations() }
        await api.list.wait(2)
        api.list.calls[1].completion.resume(returning: conversationPage([conversation(11)]))
        await retry.value
        XCTAssertEqual(store.selected?.id, 11)
        XCTAssertEqual(store.draft, "只属于 A 的草稿")
    }

    func testSameAccountRevisionChangePreservesDraftEvenIfTheUISkippedTheIntermediateRecoveryFrame() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        store.draft = "待发送"
        store.synchronize(userID: 1, revision: 2, recoveryPending: false)
        XCTAssertEqual(store.draft, "待发送")
        XCTAssertNil(store.selected)
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testDifferentAccountNeverReceivesTheSuspendedDraftOrConversation() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        await load(store, api: api)
        store.draft = "A 草稿"
        store.synchronize(userID: nil, revision: 2, recoveryPending: true)
        store.synchronize(userID: 2, revision: 3, recoveryPending: false)
        XCTAssertEqual(store.draft, "")
        XCTAssertNil(store.selected)
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertTrue(store.messages.isEmpty)
        store.synchronize(userID: 1, revision: 4, recoveryPending: false)
        XCTAssertEqual(store.draft, "")
    }

    func testFinalUnauthorizedOrExplicitLogoutDiscardsTheSuspendedDraftPermanently() async {
        let store = MessagesStore(api: API())
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        store.draft = "A 草稿"
        store.synchronize(userID: nil, revision: 2, recoveryPending: true)
        store.synchronize(userID: nil, revision: 2, recoveryPending: false)
        store.synchronize(userID: 1, revision: 3, recoveryPending: false)
        XCTAssertEqual(store.draft, "")
        XCTAssertNil(store.selected)

        store.select(conversation(11))
        store.draft = "新的 A 草稿"
        store.synchronize(userID: nil, revision: 4, recoveryPending: false)
        store.synchronize(userID: 1, revision: 5, recoveryPending: false)
        XCTAssertEqual(store.draft, "")
    }

    func testLateListThreadAndSendCannotWriteAfterAnAccountChange() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        store.draft = "A 草稿"
        let list = Task { await store.loadConversations() }
        let thread = Task { await store.loadMessages(11) }
        let send = Task { await store.send() }
        await api.list.wait()
        await api.thread.wait()
        await api.send.wait()

        store.synchronize(userID: 2, revision: 2, recoveryPending: false)
        store.select(conversation(22))
        store.draft = "B 草稿"
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)]))
        api.thread.calls[0].completion.resume(returning: messagePage([message(1)]))
        api.send.calls[0].completion.resume(returning: message(2))
        await list.value
        await thread.value
        await send.value
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertEqual(store.selected?.id, 22)
        XCTAssertEqual(store.draft, "B 草稿")
        XCTAssertFalse(store.isSending)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.errorMessage)
    }

    func testLateFailuresFromPreviousAccountCannotSetCurrentErrors() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        store.draft = "A 草稿"
        let list = Task { await store.loadConversations() }
        let thread = Task { await store.loadMessages(11) }
        let send = Task { await store.send() }
        await api.list.wait()
        await api.thread.wait()
        await api.send.wait()
        store.synchronize(userID: 2, revision: 2, recoveryPending: false)
        api.list.calls[0].completion.resume(throwing: APIError.unauthorized(""))
        api.thread.calls[0].completion.resume(throwing: URLError(.notConnectedToInternet))
        api.send.calls[0].completion.resume(throwing: APIError.unauthorized(""))
        await list.value
        await thread.value
        await send.value
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertEqual(store.draft, "")
    }

    func testSendIsSingleFlightAndFailurePreservesDraftForAnExplicitRetry() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        store.draft = "待重试"
        let first = Task { await store.send() }
        await api.send.wait()
        await store.send()
        XCTAssertEqual(api.send.calls.count, 1)
        api.send.calls[0].completion.resume(throwing: APIError.transport(URLError(.notConnectedToInternet)))
        await first.value
        XCTAssertEqual(store.draft, "待重试")
        XCTAssertEqual(store.composerReceipt, 0)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isSending)

        let retry = Task { await store.send() }
        await api.send.wait(2)
        XCTAssertEqual(api.send.calls[1].input.1, "待重试")
        XCTAssertEqual(api.send.calls[0].input.2, api.send.calls[1].input.2, "An explicit retry keeps one intent")
        api.send.calls[1].completion.resume(returning: message(1))
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)]))
        await retry.value
        XCTAssertEqual(store.messages.map { $0.id }, [1])
        XCTAssertEqual(store.composerReceipt, 1)
        XCTAssertEqual(store.draft, "")
        XCTAssertNil(store.errorMessage)
    }

    func testLateRetryDoesNotClearAnotherSourceWithTheSameText() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        var dialog = conversation(11)
        dialog.draftSource = MessageSource(type: "MARKET", id: 43, title: "耳机", priceCents: 8000, circleName: nil, circleId: nil)
        store.select(dialog)
        store.draft = "你好，还在吗"
        let first = Task { await store.send() }
        await api.send.wait()
        XCTAssertEqual(api.send.calls[0].input.3, .market(43))
        api.send.calls[0].completion.resume(throwing: URLError(.notConnectedToInternet))
        await first.value
        let key = api.send.calls[0].input.2
        store.draftSource = MessageSource(type: "POST", id: 54, title: "校园搭子", priceCents: nil, circleName: nil, circleId: nil)
        let retry = Task { await store.retryMessage(key) }
        await api.send.wait(2)
        XCTAssertEqual(api.send.calls[1].input.2, key)
        XCTAssertEqual(api.send.calls[1].input.3, .market(43))
        api.send.calls[1].completion.resume(returning: message(4))
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)]))
        await retry.value
        XCTAssertEqual(store.draftSource?.intent, .post(54))
        XCTAssertEqual(store.draft, "你好，还在吗")
        XCTAssertEqual(store.composerReceipt, 0)
        store.synchronize(userID: 2, revision: 2, recoveryPending: false)
        XCTAssertNil(store.draftSource)
        XCTAssertTrue(store.draft.isEmpty)
    }

    func testLateThreadResultCannotReplaceTheSelectedConversation() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        let old = Task { await store.loadMessages(11) }
        await api.thread.wait()
        store.select(conversation(22))
        let current = Task { await store.loadMessages(22) }
        await api.thread.wait(2)
        api.thread.calls[1].completion.resume(returning: messagePage([message(2, conversationID: 22)]))
        await current.value
        api.thread.calls[0].completion.resume(returning: messagePage([message(1)]))
        await old.value
        XCTAssertEqual(store.messages.map { $0.id }, [2])
        XCTAssertEqual(store.selected?.id, 22)
    }

    func testConversationContinuationIsSingleFlightAndFailedCursorCanBeRetried() async {
        let api = API()
        let paged = MessagesStore(api: api)
        paged.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let initial = Task { await paged.loadConversations() }
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)], cursor: "next"))
        await initial.value
        let more = Task { await paged.loadMoreConversations() }
        await api.list.wait(2)
        await paged.loadMoreConversations()
        XCTAssertEqual(api.list.calls.count, 2)
        api.list.calls[1].completion.resume(throwing: URLError(.networkConnectionLost))
        await more.value
        XCTAssertEqual(paged.conversations.map(\.id), [11])
        XCTAssertNotNil(paged.conversationPageError)
        let retry = Task { await paged.loadMoreConversations() }
        await api.list.wait(3)
        XCTAssertEqual(api.list.calls[2].input, "next")
        api.list.calls[2].completion.resume(returning: conversationPage([conversation(11), conversation(12)]))
        await retry.value
        XCTAssertEqual(paged.conversations.map(\.id), [11, 12])
        XCTAssertFalse(paged.hasMoreConversations)
    }

    func testInitialConversationOutsideTheFirstPageUsesTheExactLookup() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let load = Task { await store.loadConversations(initialConversationID: 99) }
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)], cursor: "more"))
        await api.exact.wait()
        XCTAssertEqual(api.exact.calls[0].input, 99)
        api.exact.calls[0].completion.resume(returning: conversation(99))
        await load.value
        XCTAssertEqual(store.selected?.id, 99)
        XCTAssertEqual(api.list.calls.count, 1)
    }

    func testReconnectionRefreshCannotReplaceAnOpeningConversation() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let open = Task { await store.loadConversations(initialConversationID: 99) }
        await api.list.wait()
        api.immediateList = conversationPage([conversation(11)])
        // A ready event delivers both receipts and message updates.
        await store.refreshConversationList()
        await store.refreshConversationList()
        XCTAssertTrue(store.conversations.isEmpty)
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(99)]))
        await open.value
        XCTAssertEqual(store.selected?.id, 99)
        store.select(nil)
        await store.refreshConversationList()
        XCTAssertEqual(store.conversations.map(\.id), [11])
        XCTAssertNil(store.selected)
    }

    func testLiveRefreshRespectsExactLookupUntilTheUserPicksAGroup() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        api.immediateList = conversationPage([conversation(11)])
        let open = Task { await store.loadConversations(initialConversationID: 99) }
        await api.exact.wait()
        api.immediateList = conversationPage([conversation(99)])
        await store.refreshConversationList()
        XCTAssertEqual(store.conversations.map(\.id), [11])
        store.select(nil)
        await store.refreshConversationList()
        XCTAssertEqual(store.conversations.map(\.id), [99])
        api.exact.calls[0].completion.resume(returning: conversation(99))
        await open.value
        XCTAssertNil(store.selected)
        XCTAssertFalse(store.isLoading)
    }

    func testPassiveEventsNeverConsumeTheSuspendedDraftDestination() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false, school: 8)
        store.select(conversation(11))
        store.draft = "保留这段未发的回复"
        store.suspend()
        store.synchronize(userID: 1, revision: 1, recoveryPending: false, school: 8)
        api.immediateList = conversationPage([conversation(11)])
        await store.refreshConversationList()
        XCTAssertNil(store.selected)
        await store.loadConversations()
        XCTAssertEqual(store.selected?.id, 11)
        XCTAssertEqual(store.draft, "保留这段未发的回复")
    }

    func testCancelledOpenDoesNotRestoreItsTargetOrHoldTheNewList() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let open = Task { await store.loadConversations(initialConversationID: 99) }
        await api.list.wait()
        open.cancel()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(99)]))
        await open.value
        XCTAssertNil(store.selected)
        XCTAssertTrue(store.conversations.isEmpty)
        api.immediateList = conversationPage([conversation(11)])
        await store.refreshConversationList()
        XCTAssertEqual(store.conversations.map(\.id), [11])
    }

    func testPickingAGroupBeforeTheListReturnsCancelsJustTheDirectDestination() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let load = Task { await store.loadConversations(initialConversationID: 99) }
        await api.list.wait()
        store.select(nil)
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(99)]))
        await load.value
        XCTAssertEqual(store.conversations.map(\.id), [99])
        XCTAssertNil(store.selected)
        XCTAssertFalse(store.isLoading)
        XCTAssertTrue(api.exact.calls.isEmpty)
        XCTAssertTrue(api.thread.calls.isEmpty)
    }

    func testLateSourceLookupCannotReopenDirectChatAfterAnotherChatWasClosed() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let load = Task { await store.loadConversations(initialConversationID: 99) }
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([conversation(11)]))
        await api.exact.wait()
        store.select(conversation(11))
        store.select(nil)
        api.exact.calls[0].completion.resume(returning: conversation(99))
        await load.value
        XCTAssertNil(store.selected)
        XCTAssertTrue(api.thread.calls.isEmpty)
        XCTAssertNil(store.conversationError)
    }

    func testLateDeniedLookupDoesNotReplaceActiveGroupWithAnError() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        let load = Task { await store.loadConversations(initialConversationID: 99) }
        await api.list.wait()
        api.list.calls[0].completion.resume(returning: conversationPage([]))
        await api.exact.wait()
        store.select(nil)
        api.exact.calls[0].completion.resume(throwing: URLError(.userAuthenticationRequired))
        await load.value
        XCTAssertNil(store.selected)
        XCTAssertNil(store.conversationError)
        XCTAssertFalse(store.isLoading)
    }

    func testReplyJumpsPreserveTheLiveTailAndDraftAcrossHistoryPages() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        let first = Task { await store.loadMessages(11) }
        await api.thread.wait()
        api.thread.calls[0].completion.resume(returning: messagePage([message(12), message(11)], cursor: "a"))
        await first.value
        store.draft = "回来写完"
        let start = store.scrollToBottomRevision
        let other = await store.locate(message: 2, in: 22)
        XCTAssertEqual(other, .unavailable)
        let locate = Task { await store.locate(message: 2, in: 11) }
        await api.thread.wait(2)
        api.thread.calls[1].completion.resume(returning: messagePage([message(4)], cursor: "b"))
        await api.thread.wait(3)
        api.thread.calls[2].completion.resume(returning: messagePage([message(2)], cursor: "c"))
        let destination = await locate.value
        XCTAssertEqual(destination, .found)
        XCTAssertEqual(store.messages.map(\.id), [2,4,11,12])
        XCTAssertEqual(store.draft, "回来写完")
        XCTAssertEqual(store.scrollToBottomRevision, start)
        let missing = await store.locate(message: 3, in: 11)
        XCTAssertEqual(missing, .unavailable)
        let stale = Task { await store.locate(message: 1, in: 11) }
        await api.thread.wait(4)
        store.select(conversation(22))
        store.select(conversation(11))
        api.thread.calls[3].completion.resume(returning: messagePage([message(1)]))
        let interrupted = await stale.value
        XCTAssertEqual(interrupted, .interrupted)
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testHistoryPrependsWithoutMovingTheTailAndRejectsLateResultsAfterSwitchingBack() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        let initial = Task { await store.loadMessages(11) }
        await api.thread.wait()
        api.thread.calls[0].completion.resume(returning: messagePage([message(3), message(2)], cursor: "older"))
        await initial.value
        let scrollRevision = store.scrollToBottomRevision
        let older = Task { await store.loadOlderMessages() }
        await api.thread.wait(2)
        await store.loadOlderMessages()
        XCTAssertEqual(api.thread.calls.count, 2)
        api.thread.calls[1].completion.resume(returning: messagePage([message(2), message(1)], cursor: "oldest"))
        await older.value
        XCTAssertEqual(store.messages.map(\.id), [1, 2, 3])
        XCTAssertEqual(store.scrollToBottomRevision, scrollRevision)
        let stale = Task { await store.loadOlderMessages() }
        await api.thread.wait(3)
        store.select(conversation(22))
        store.select(conversation(11))
        api.thread.calls[2].completion.resume(returning: messagePage([message(0)]))
        await stale.value
        XCTAssertTrue(store.messages.isEmpty)
    }

    func testSuccessfulSendDoesNotSkipMessagesMissingBetweenTwoSyncPages() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        await load(store, api: api)
        store.draft = "新消息"
        let send = Task { await store.send() }
        await api.send.wait()
        api.send.calls[0].completion.resume(returning: message(100))
        await api.list.wait(2)
        api.list.calls[1].completion.resume(returning: conversationPage([conversation(11)]))
        await send.value
        let sync = Task { await store.synchronizeMessages() }
        await api.thread.wait(2)
        XCTAssertEqual(api.thread.calls[1].input.afterID, 1, "The saved outgoing ID is not the sync position")
        api.thread.calls[1].completion.resume(returning: messagePage((2...41).map { message(Int64($0)) }, cursor: "forward"))
        await api.thread.wait(3)
        XCTAssertEqual(api.thread.calls[2].input.cursor, "forward")
        XCTAssertNil(api.thread.calls[2].input.afterID)
        api.thread.calls[2].completion.resume(returning: messagePage((42...81).map { message(Int64($0)) }, cursor: "forward-2"))
        await api.thread.wait(4)
        api.thread.calls[3].completion.resume(returning: messagePage((82...100).map { message(Int64($0)) }))
        await sync.value
        XCTAssertEqual(store.messages.map(\.id), (1...100).map(Int64.init))
        XCTAssertNil(store.syncError)
    }

    func testLostSendResponseIsReconciledByClientIntentWithoutResending() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        await load(store, api: api)
        store.draft = "响应丢失"
        let send = Task { await store.send() }
        await api.send.wait()
        let key = api.send.calls[0].input.2
        api.send.calls[0].completion.resume(throwing: URLError(.networkConnectionLost))
        await send.value
        XCTAssertEqual(store.pendingMessages.count, 1)
        let sync = Task { await store.synchronizeMessages() }
        await api.thread.wait(2)
        let saved = MessageView(id: 2, conversationId: 11, senderId: 1, receiverId: 10,
                                content: "响应丢失", read: false, createdAt: nil, clientMessageId: key)
        api.thread.calls[1].completion.resume(returning: messagePage([saved]))
        await sync.value
        XCTAssertTrue(store.pendingMessages.isEmpty)
        XCTAssertEqual(store.draft, "")
        XCTAssertEqual(api.send.calls.count, 1)
        XCTAssertEqual(store.messages.map(\.id), [1, 2])
    }

    func testRecoveringTheSameOwnerPreservesTheFailedIntentWithoutAutomaticallySendingIt() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        store.draft = "身份恢复后仍可重试"
        let send = Task { await store.send() }
        await api.send.wait()
        let key = api.send.calls[0].input.2
        store.synchronize(userID: nil, revision: 2, recoveryPending: true)
        XCTAssertTrue(store.pendingMessages.isEmpty)
        api.send.calls[0].completion.resume(throwing: URLError(.networkConnectionLost))
        await send.value
        store.synchronize(userID: 1, revision: 3, recoveryPending: false)
        store.select(conversation(11))
        XCTAssertEqual(store.pendingMessages.first?.id, key)
        XCTAssertFalse(store.isSending)
        XCTAssertEqual(api.send.calls.count, 1)
        store.synchronize(userID: 2, revision: 4, recoveryPending: false)
        store.select(conversation(11))
        XCTAssertTrue(store.pendingMessages.isEmpty)
    }

    func testAnEventDuringInitialLoadTriggersOneFollowupSync() async {
        let api = API()
        let store = MessagesStore(api: api)
        store.synchronize(userID: 1, revision: 1, recoveryPending: false)
        store.select(conversation(11))
        let initial = Task { await store.loadMessages(11) }
        await api.thread.wait()
        await store.loadMessages(11)
        XCTAssertEqual(api.thread.calls.count, 1)
        api.thread.calls[0].completion.resume(returning: messagePage([message(1)]))
        await api.thread.wait(2)
        XCTAssertEqual(api.thread.calls[1].input.afterID, 1)
        api.thread.calls[1].completion.resume(returning: messagePage([message(2)]))
        await initial.value
        XCTAssertEqual(store.messages.map(\.id), [1, 2])
        XCTAssertFalse(store.isSyncing)
    }
}
