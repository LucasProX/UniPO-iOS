import Foundation
import XCTest
@testable import UniPOCore

@MainActor
final class CampusStreamTests: XCTestCase {
    func testPreviewRemovesBlankLinesButPreservesParagraphsAndSource() async {
        let text = " \n第一段\r\n　\t\r\n\r\n 第二段 👩🏻‍🎓\u{2028}\u{2029}第三段\n\n"
        XCTAssertEqual(CampusPreview.body(text), "第一段\n 第二段 👩🏻‍🎓\n第三段")
        XCTAssertEqual(CampusPreview.body("一\n二\n\n\n三\n四"),"一\n二\n三\n四")
        XCTAssertEqual(CampusPreview.body("图书馆  见"),"图书馆  见")
        XCTAssertTrue(CampusPreview.body("\n\n　\t\r\n").isEmpty)
        XCTAssertTrue(text.hasSuffix("第三段\n\n"))
    }

    func testOnlyLinkedDailyExperienceChangesSourceWithoutAffectingLabelsOrLane() async throws {
        var post = try XCTUnwrap(fixture().items.first?.post)
        post.labels = ["专业经验", "经验", "日常"]
        post.attachment = try JSONDecoder().decode(CampusAttachment.self, from:
            Data(#"{"kind":"GUIDE","title":"实习","url":"unipo://guide/internship"}"#.utf8))
        XCTAssertEqual(post.streamSourceTitle, "日常")
        XCTAssertNil(post.activeGuide)
        post.guide = "  "
        XCTAssertFalse(post.isPathwayExperience)
        post.guide = "internship"
        XCTAssertEqual(post.streamSourceTitle,"专业经验")
        XCTAssertEqual(post.campusLane,.daily)
        XCTAssertEqual(post.authorLabels, ["专业经验", "经验", "日常"])
        post.lane = "FUN"
        XCTAssertEqual(post.streamSourceTitle, "校园趣事")
        post.wall = WallCard(kind:"QUESTION", category:nil, place:nil, moment:nil, state:"OPEN",
                             capacity:0, joined:0, waiting:0, answerId:nil, version:1)
        post.lane = "DAILY"
        XCTAssertFalse(post.isPathwayExperience)
        post.lane = "QUESTION"
        XCTAssertEqual(post.streamSourceTitle,"求助")
        XCTAssertEqual(post.activeGuide,"internship")
    }

    func testExpiredPostKeepsSourceAndOriginalButHidesEveryLinkedEntrance() async throws {
        let data = #"""
        {"id":1,"board":"school","lane":"DAILY","title":"经历","content":"原文","expired":true,
         "guide":"internship","activity":{"id":17,"title":"实践"},
         "attachment":{"kind":"DISH","title":"晚餐","url":"unipo://dish/3"},
         "author":{"id":10,"uid":"person","nickname":"同学","role":"USER","level":1}}
        """#
        let expired = try JSONDecoder().decode(PostView.self, from:Data(data.utf8))
        XCTAssertFalse(expired.hasVisibleLink)
        XCTAssertNil(expired.activeGuide)
        XCTAssertNil(expired.visibleAttachment)
        XCTAssertEqual(expired.activity?.id,17)
        XCTAssertEqual(expired.streamSourceTitle,"专业经验")
        XCTAssertEqual(expired.attachment?.title,"晚餐")
        let current = try JSONDecoder().decode(PostView.self, from:Data(data.replacingOccurrences(of:"true",with:"false").utf8))
        XCTAssertTrue(current.hasVisibleLink)
        XCTAssertEqual(current.activeGuide,"internship")
        XCTAssertEqual(current.visibleAttachment?.title,"晚餐")
    }

    func testWallSwipeOnlyExitsAtAnOuterBoundary() async {
        XCTAssertNil(CampusPaging.step(startX:5,dx:140,dy:0,projectedX:140))
        XCTAssertNil(CampusPaging.step(startX:100,dx:120,dy:100,projectedX:220))
        XCTAssertNil(CampusPaging.step(startX:100,dx:34,dy:2,projectedX:-212))
        XCTAssertNil(CampusPaging.step(startX:100,dx:12,dy:2,projectedX:220))
        XCTAssertEqual(CampusPaging.step(startX:100,dx:-53,dy:3,projectedX:-167),1)
        for lane in CampusLane.wall {
            XCTAssertEqual(CampusPaging.step(startX:130,dx:96,dy:12,projectedX:130,wall:lane),lane == .all ? -1 : nil)
            XCTAssertEqual(CampusPaging.step(startX:153,dx:-96,dy:4,projectedX:-111,wall:lane),lane == .other ? 1 : nil)
        }
        XCTAssertNil(CampusPaging.step(startX:100,dx:100,dy:20,projectedX:190,wall:.letter))
    }

    private func fixture() throws -> CampusStreamPage {
        let text = #"""
        {"items":[
            {"id":"P:7","post":{"id":7,"title":"湖边写生","content":"我在桥下","board":"school","lane":"DAILY","tags":["日常"],
                "labels":["表白墙","求助"],"author":{"id":10,"uid":"person","nickname":"同学","role":"USER","level":1}}},
            {"id":"T:7","circleName":"晚霞研究社","topic":{"id":7,"circleId":191,"title":"等天晴","content":"下周集合",
                "author":{"id":10,"uid":"person","nickname":"同学"},"pinned":false,"replies":2,
                "labels":["素描"],"canDelete":false,"createdAt":"2026-12-29T07:00:01+08:00"}}
        ],"hasMore":true,"nextCursor":"window-1","limit":20}
        """#
        return try JSONDecoder().decode(CampusStreamPage.self, from: Data(text.utf8))
    }

    func testEqualNumbersStaySeparateWhenUpdatingOrRevokingOneSource() async throws {
        let page = try fixture()
        let store = FeedStore(loadStream: { _, _, _ in page })
        await store.refresh()
        XCTAssertEqual(store.items.map(\.id), ["P:7", "T:7"])
        XCTAssertEqual(store.posts.first?.authorLabels, ["表白墙", "求助"])
        XCTAssertEqual(store.posts.first?.campusLane, .daily)
        XCTAssertEqual(store.posts.first?.isLetter, false)
        await store.loadMore()
        XCTAssertEqual(store.items.count, 2)
        XCTAssertFalse(store.hasMore, "Repeated cursor must not loop")
        store.remove(postID: 7)
        XCTAssertEqual(store.items.map(\.id), ["T:7"])
        store.remove(circleID: 191)
        XCTAssertTrue(store.items.isEmpty)
        await store.refresh()
        store.remove(discussionID: 7)
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        store.clear()
        XCTAssertFalse(store.hasMore)
        XCTAssertTrue(store.items.isEmpty)
    }

    func testMembershipLossMasksPrivateAttachmentsOnlyForMatchingCircle() async throws {
        let page = try fixture()
        let store = FeedStore(loadStream: { _, _, _ in page })
        await store.refresh()
        var po = try XCTUnwrap(store.posts.first)
        let json = #"{"kind":"FILE","title":"活动花名册","detail":"成员资料 · 5 KB","url":"unipo://circle/191/file/9"}"#
        po.attachment = try JSONDecoder().decode(CampusAttachment.self, from: Data(json.utf8))
        store.replace(po)
        store.remove(circleID: 192)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.posts.first?.attachment?.target, .resource(191, 9))
        store.remove(circleID: 191)
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        XCTAssertNil(store.posts.first?.attachment)
        XCTAssertEqual(store.posts.first?.title, "湖边写生")
    }

    func testDetailDismissalHidesPrivateContentUntilAReplayGrantsAccess() async throws {
        let fixture = try fixture()
        var po = try XCTUnwrap(fixture.items[0].post)
        let json = #"{"kind":"FILE","title":"圈内笔记","url":"unipo://circle/191/file/9"}"#
        po.attachment = try JSONDecoder().decode(CampusAttachment.self, from: Data(json.utf8))
        var mode = 0
        var cursors = [String]()
        let store = FeedStore(loadStream: { _, token, _ in
            cursors.append(token ?? "start")
            if mode == 1 { throw URLError(.notConnectedToInternet) }
            let rows: [CampusStreamItem] = mode == 0 ? [.post(po), fixture.items[1]] : [fixture.items[0]]
            return CampusStreamPage(items: rows, nextCursor: nil, hasMore: false, limit: 20, resumeCursor: "prior")
        })
        await store.refresh()
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.posts.first?.attachment?.target, .resource(191, 9))
        store.returnedFromDetail()
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        XCTAssertNil(store.posts.first?.attachment)
        XCTAssertTrue(store.requiresRefresh)
        mode = 1
        await store.refresh(preservingWindow: true)
        XCTAssertNotNil(store.errorMessage)
        store.replace(po)
        XCTAssertNil(store.posts.first?.attachment, "An old metrics update cannot restore a hidden preview")
        XCTAssertTrue(store.requiresRefresh)
        mode = 2
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(cursors, ["start", "prior", "prior"])
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        store.replace(po)
        XCTAssertNil(store.posts.first?.attachment)
        XCTAssertFalse(store.requiresRefresh)
        store.returnedFromDetail()
        XCTAssertFalse(store.requiresRefresh, "A public-only stationary window has no membership to recheck")
        mode = 0
        await store.refresh()
        XCTAssertEqual(store.posts.first?.attachment?.target, .resource(191, 9))
    }

    func testDetailDismissalInvalidatesLatePaginationEvenWhenStartingFromPublicRows() async throws {
        let source = try fixture()
        var continuation: CheckedContinuation<CampusStreamPage, Never>?
        let store = FeedStore(loadStream: { _, token, _ in
            if token != nil { return await withCheckedContinuation { continuation = $0 } }
            return CampusStreamPage(items: [source.items[0]], nextCursor: "next", hasMore: true, limit: 20)
        })
        await store.refresh()
        let loading = Task { await store.loadMore() }
        for _ in 0..<1_000 where continuation == nil { await Task.yield() }
        let pending = try XCTUnwrap(continuation)
        store.returnedFromDetail()
        pending.resume(returning: source)
        await loading.value
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        XCTAssertTrue(store.requiresRefresh)
        XCTAssertFalse(store.isLoadingMore)
        XCTAssertFalse(store.hasMore)
    }

    func testWallPublicationRestartsChronologyEvenIfARecheckIntervenes() async throws {
        let source = try fixture()
        let old = source.items[0]
        let json = #"{"id":8,"board":"school","lane":"DAILY","title":"新作","content":"今天天晴","author":{"id":2,"uid":"uid","nickname":"作者","role":"USER","level":1}}"#
        let newest = try JSONDecoder().decode(PostView.self, from: Data(json.utf8))
        for board in ["ALL", "DAILY"] {
            var rows: [CampusStreamItem] = [old]
            let store = FeedStore(loadStream: { lane, cursor, _ in
                XCTAssertEqual(lane, board)
                XCTAssertNil(cursor)
                return CampusStreamPage(items: rows, nextCursor: nil, hasMore: false, limit: 20)
            })
            await store.refresh(board: board)
            store.invalidateWindow(restartRanking: true)
            store.remove(circleID: nil)
            rows = [.post(newest), old]
            await store.refresh(board: board, preservingWindow: true)
            XCTAssertEqual(store.items.map(\.id), ["P:8", "P:7"])
        }
    }

    func testAutomaticRevalidationUsesFreshCursorsAndPreservesOnlySurvivingIDs() async throws {
        let original = try fixture()
        let po = original.items[0], topic = original.items[1]
        var requests: [String] = []
        var restoring = false
        let store = FeedStore(loadStream: { _, cursor, _ in
            requests.append(cursor ?? "start")
            if cursor == nil {
                return CampusStreamPage(items: [restoring ? topic : po], nextCursor: restoring ? "second" : "old",
                                        hasMore: true, limit: 20)
            }
            return CampusStreamPage(items: [restoring ? po : topic], nextCursor: nil, hasMore: false, limit: 20)
        })
        await store.refresh()
        await store.loadMore()
        XCTAssertFalse(store.requiresRefresh)
        XCTAssertEqual(store.items.map(\.id), ["P:7","T:7"])
        store.remove(circleID: nil)
        XCTAssertTrue(store.requiresRefresh)
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        restoring = true
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(requests, ["start","old","start","second"])
        XCTAssertEqual(store.items.map(\.id), ["P:7","T:7"])
        XCTAssertFalse(store.requiresRefresh)
        await store.refresh()
        XCTAssertEqual(store.items.map(\.id), ["T:7"])
        XCTAssertTrue(store.hasMore)
    }

    func testReturnReplaysEachBandWithFreshContentAndManualRefreshRestartsRanking() async throws {
        let original = try fixture()
        let po = original.items[0], topic = original.items[1]
        var inputs: [String] = []
        var revoked = false
        let store = FeedStore(loadStream: { _, token, _ in
            inputs.append(token ?? "live")
            switch token {
            case "continue", "second-band":
                return CampusStreamPage(items: revoked ? [] : [topic], nextCursor: nil,
                                        hasMore: false, limit: 20, resumeCursor: token == "continue" ? "second-band" : nil)
            default:
                return CampusStreamPage(items: [po], nextCursor: "continue", hasMore: true,
                                        limit: 20, resumeCursor: token == nil ? "first-band" : nil)
            }
        })
        await store.refresh()
        await store.loadMore()
        XCTAssertEqual(store.items.map(\.id), ["P:7", "T:7"])
        for _ in 0..<2 {
            store.remove(circleID: nil)
            await store.refresh(preservingWindow: true)
            XCTAssertEqual(Array(inputs.suffix(2)), ["first-band", "second-band"])
            XCTAssertEqual(store.items.map(\.id), ["P:7", "T:7"])
        }
        revoked = true
        store.invalidateWindow()
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
        await store.refresh()
        XCTAssertEqual(inputs.last, "live")
        store.invalidateWindow(restartRanking: true)
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(inputs.last, "live")
        store.clear(revision: 77)
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(inputs.last, "live")
        await store.refresh(board: "following", preservingWindow: true)
        XCTAssertEqual(inputs.last, "live")
    }

    func testOnlyExpiredBookmarkIsRetriedAndIdentityChangesDropIt() async throws {
        let row = try fixture().items[0]
        var inputs: [String] = []
        var status = 400
        let store = FeedStore(loadStream: { _, token, _ in
            inputs.append(token ?? "fresh")
            if token != nil {
                throw APIError.server(code: "EXAMPLE", message: "请重试", status: status)
            }
            return CampusStreamPage(items: [row], nextCursor: nil, hasMore: false, limit: 20, resumeCursor: "old")
        })
        await store.refresh()
        store.invalidateWindow()
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(inputs, ["fresh", "old", "fresh"])
        XCTAssertNil(store.errorMessage)
        status = 403
        store.invalidateWindow()
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(inputs, ["fresh", "old", "fresh", "old"])
        XCTAssertNotNil(store.errorMessage)
        store.clear(revision: 44)
        await store.refresh(preservingWindow: true)
        XCTAssertEqual(inputs.last, "fresh")
        XCTAssertNil(store.errorMessage)
    }

    func testResumeCursorDecodesAsAnOptionalContractAddition() throws {
        XCTAssertNil(try fixture().resumeCursor)
        let bytes = Data(#"{"items":[],"hasMore":false,"resumeCursor":"entry","limit":20}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(CampusStreamPage.self, from: bytes).resumeCursor, "entry")
    }

    func testBlockDiscardsLatePageAndHidesAllPotentialCircleOwnerReferences() async throws {
        let original = try fixture()
        var continuation: CheckedContinuation<CampusStreamPage, Never>?
        let store = FeedStore(loadStream: { _, cursor, _ in
            if cursor == nil { return original }
            return await withCheckedContinuation { continuation = $0 }
        })
        await store.refresh()
        let loading = Task { await store.loadMore() }
        for _ in 0..<1_000 where continuation == nil { await Task.yield() }
        let pending = try XCTUnwrap(continuation)
        store.remove(blockedUID: "person")
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(store.isLoadingMore)
        XCTAssertFalse(store.hasMore)
        pending.resume(returning: original)
        await loading.value
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.requiresRefresh)
        await store.refresh()
        store.remove(blockedUID: "otherOwner")
        XCTAssertEqual(store.items.map(\.id), ["P:7"])
    }

    func testSchoolWallExcludesCollegeAndMajorDuringLoadAndUpdates() async throws {
        let page = try fixture()
        var rows = Array(page.items.prefix(1))
        for (number,board) in [(8,"college"), (9,"major")] {
            let json = #"{"id":\#(number),"board":"\#(board)","lane":"DAILY","title":"画室","content":"散步","author":{"id":2,"uid":"uid","nickname":"作者","role":"USER","level":1}}"#
            rows.append(.post(try JSONDecoder().decode(PostView.self, from: Data(json.utf8))))
        }
        let store = FeedStore(loadStream: { _, _, _ in
            CampusStreamPage(items: rows, nextCursor: nil, hasMore: false, limit: 20)
        })
        for board in ["ALL", "DAILY"] {
            await store.refresh(board: board)
            XCTAssertEqual(store.items.map(\.id), ["P:7"])
            let json = #"{"id":7,"board":"major","lane":"DAILY","title":"画室","content":"散步","author":{"id":2,"uid":"uid","nickname":"作者","role":"USER","level":1}}"#
            store.replace(try JSONDecoder().decode(PostView.self, from: Data(json.utf8)))
            XCTAssertTrue(store.items.isEmpty)
        }
        await store.refresh(board: "recommend")
        XCTAssertEqual(store.items.map(\.id), ["P:7","P:8","P:9"])
    }

    func testDiscussionWindowRetainsPageTwoAndUpdatesItsRootAfterReply() async throws {
        let list = CommunityList<ChannelTopic>()
        var count = 0
        var cursors: [String] = []
        func fetch(_ cursor: String?) async throws -> CommunityPage<ChannelTopic> {
            cursors.append(cursor ?? "start")
            let range = cursor == nil ? 1...20 : 21...21
            let values = try range.map { number in
                let json = #"{"id":\#(number),"circleId":3,"parentId":100,"content":"测试","title":"","author":{"id":2,"uid":"uid","nickname":"作者"},"pinned":false,"replies":\#(number == 21 ? count : 0),"canDelete":false,"createdAt":"2026-10-01T10:00:00Z"}"#
                return try JSONDecoder().decode(ChannelTopic.self, from: Data(json.utf8))
            }
            return CommunityPage(items: values, nextCursor: cursor == nil ? "next-\(count)" : nil,
                                 hasMore: cursor == nil, limit: 20)
        }
        await list.reload(loader: fetch)
        await list.reload(more: true, loader: fetch)
        count = 1
        await list.reload(preservingWindow: true, loader: fetch)
        XCTAssertEqual(list.rows.count, 21)
        XCTAssertEqual(list.rows.last?.id, 21)
        XCTAssertEqual(list.rows.last?.replies, 1)
        XCTAssertEqual(cursors, ["start","next-0","start","next-1"])
        list.clear(preservingWindow: true)
        XCTAssertTrue(list.rows.isEmpty)
        XCTAssertNil(list.cursor)
        await list.reload(preservingWindow: true, loader: fetch)
        XCTAssertEqual(list.rows.count, 21)
        list.clear()
        await list.reload(preservingWindow: true, loader: fetch)
        XCTAssertEqual(list.rows.count, 20)
    }

    func testSourceMismatchAndNonRootTopicsDoNotDecode() async throws {
        let po = #"{"id":7,"board":"school","title":"画室","content":"散步","author":{"id":2,"uid":"uid","nickname":"作者","role":"USER","level":1}}"#
        let reply = #"{"id":7,"circleId":11,"parentId":3,"title":"","content":"回复","author":{"id":2,"uid":"uid","nickname":"作者"},"pinned":false,"replies":0,"canDelete":false,"createdAt":"2026-10-01T10:00:00Z"}"#
        for entry in [
            #"{"id":"T:7","post":\#(po)}"#,
            #"{"id":"P:8","post":\#(po)}"#,
            #"{"id":"P:7","post":\#(po),"topic":\#(reply)}"#,
            #"{"id":"T:7","circleName":"同好","topic":\#(reply)}"#
        ] {
            XCTAssertThrowsError(try JSONDecoder().decode(CampusStreamItem.self, from: Data(entry.utf8)))
        }
    }

    func testLabelLimitsAndIdempotentDraftIntentIncludeTheReplyTarget() async throws {
        let values = CampusLabels.split("#表白墙 #求助 旅行 心情好 荷花，有风 散步 ＃旅行")
        XCTAssertEqual(values.count, 7)
        XCTAssertNil(CampusLabels.issue(values))
        XCTAssertNil(CampusLabels.issue([String(repeating: "🎨", count: 40)]))
        XCTAssertNotNil(CampusLabels.issue([String(repeating: "🎨", count: 41)]))
        XCTAssertFalse(CampusLane.wall.contains(.letter))
        var draft = DiscussionDraft()
        draft.body = "周末可以"
        draft.replyTo = 41
        try draft.prepare()
        let original = draft.intent
        try draft.prepare()
        XCTAssertEqual(draft.intent, original)
        draft.replyTo = 42
        try draft.prepare()
        XCTAssertNotEqual(draft.intent, original)
        let targeting = draft.intent
        draft.labelText = "写生"
        try draft.prepare()
        XCTAssertNotEqual(draft.intent, targeting)
        let restored = try JSONDecoder().decode(DiscussionDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(restored, draft)
        let legacy = #"{"board":"school","title":"","content":"老草稿","tags":["日常","摄影"],"images":[]}"#
        let old = try JSONDecoder().decode(ComposeDraft.self, from: Data(legacy.utf8))
        XCTAssertNil(old.labelText)
        XCTAssertEqual(old.tags.last, "摄影")
    }
}
