import Foundation
import XCTest
@testable import UniPOCore

final class AttachmentTests: XCTestCase {
    func testEditingTextDoesNotTurnAnInvitationIntoThePermanentCard() throws {
        let invite = try campusCard("CIRCLE",detail:"加入查看",state:"JOIN",link:.channel(5))
        XCTAssertEqual(invite.target, .channel(5))
        XCTAssertNil(invite.editPreviewURL)
        let circle = try campusCard("CIRCLE",detail:"摄影",state:"JOINED",link:.channel(5))
        XCTAssertEqual(circle.editPreviewURL, CampusLink.channel(5).attachmentURL)
        let file = try campusCard("FILE",detail:"拍摄",state:"OPEN",link:.resource(5,24))
        XCTAssertEqual(file.editPreviewURL,"unipo://circle/5/file/24")
        XCTAssertNil(CampusAttachment.editValue(changed:false,selection:invite.url))
        XCTAssertNil(CampusAttachment.editValue(changed:false,selection:file.url))
        XCTAssertNil(CampusAttachment.editValue(changed:false,selection:nil))
        XCTAssertEqual(CampusAttachment.editValue(changed:true,selection:nil),"")
        XCTAssertEqual(CampusAttachment.editValue(changed:true,selection:circle.url),circle.url)
    }

    func testAuthorTitleDoesNotIdentifyUploadedFileOrRevealInvitationMetadata() throws {
        func read(_ kind:String = "FILE",_ extra:String = "") throws -> CampusAttachment {
            let raw = #"{"kind":"\#(kind)","url":"unipo://circle/5/file/24","title":"数学笔记.pdf"\#(extra)}"#
            return try JSONDecoder().decode(CampusAttachment.self, from: Data(raw.utf8))
        }
        let file = try read("FILE", #","fileName":"原始笔记.Md""#)
        XCTAssertEqual(file.resourceName, "原始笔记.Md")
        XCTAssertEqual(file.resourceType, "MD")
        XCTAssertNil(try read().resourceType)
        XCTAssertNil(try read("FILE", #","state":"JOIN","fileName":"文稿.txt""#).resourceName)
        XCTAssertNil(try read("CIRCLE", #","fileName":"文稿.txt""#).resourceName)
        XCTAssertNil(try read("FILE", #","fileName":"../文稿.txt""#).resourceType)
        XCTAssertNil(try read("UNAVAILABLE", #","fileName":"文稿.txt""#).resourceName)
    }

    func testQuotedTextOnlyForVisibleSourcePost() throws {
        let raw = #"{"kind":"POST","url":"unipo://post/24","title":"数学笔记","excerpt":"  第一章  "}"#
        func decode(_ value:String) throws -> CampusAttachment {
            try JSONDecoder().decode(CampusAttachment.self, from:Data(value.utf8))
        }
        let post = try decode(raw)
        XCTAssertEqual(post.quotedText, "第一章")
        XCTAssertTrue(post.requiresPreviewRefresh)
        XCTAssertNil(try decode(raw.replacingOccurrences(of:"第一章",with:"数学笔记")).quotedText)
        XCTAssertNil(try decode(raw.replacingOccurrences(of:"POST",with:"UNAVAILABLE")).quotedText)
        XCTAssertNil(try decode(raw.replacingOccurrences(of:"post/24",with:"market/24")).quotedText)
    }

    private func campusCard(_ kind: String, detail: String, state: String? = nil, excerpt: String? = nil,
                            link: CampusLink = .entry(17)) throws -> CampusAttachment {
        var data = ["kind": kind, "title": "西区", "detail": detail]
        data["url"] = link.attachmentURL
        data["state"] = state
        data["excerpt"] = excerpt
        return try JSONDecoder().decode(CampusAttachment.self, from: JSONSerialization.data(withJSONObject: data))
    }

    func testEntryCardsUseOnlyThePublicDishOrPlaceSummary() throws {
        let place = try campusCard("PLACE", detail: " 打印 ", excerpt: " 西区图书馆\n  北门  ")
        XCTAssertEqual(place.entryCategory, "打印")
        XCTAssertEqual(place.entrySummary, "西区图书馆 北门")
        XCTAssertNil(place.quotedText)
        let window = String(repeating: "第一食堂二楼", count: 8) + " 07 号窗口"
        let dish = try campusCard("DISH", detail: "食堂指南", excerpt: window)
        XCTAssertNil(dish.entryCategory)
        XCTAssertEqual(dish.entrySummary, window)
        for value in [nil, "  ", "  食堂指南 ", " 西区 ", " 面食 ", "北\u{0}门"] {
            XCTAssertNil(try campusCard("DISH", detail: "面食", excerpt: value).entrySummary)
        }
        for kind in ["CAT", "POST", "FILE", "UNKNOWN"] {
            XCTAssertNil(try campusCard(kind, detail: "校内", excerpt: "树下").entrySummary)
        }
        for state in ["JOIN", "UNAVAILABLE", "HIDDEN"] {
            XCTAssertNil(try campusCard("PLACE", detail: "地点", state: state, excerpt: "北门").entrySummary)
        }
        XCTAssertNil(try campusCard("PLACE", detail: "地点", excerpt: "北门", link: .post(17)).entrySummary)
    }

    func testPollDeadlineMustBeValidAndOnlyServiceStateCanCloseIt() throws {
        let deadline = "2月29日 09:08 截止"
        let open = try campusCard("POLL", detail: "投票", state: "OPEN", excerpt: deadline)
        XCTAssertEqual(open.entrySummary, deadline)
        XCTAssertNil(open.entryCategory)
        XCTAssertEqual(open.action, "去看看")
        let old = try campusCard("POLL", detail: "初选", state: "CLOSED")
        XCTAssertEqual(old.entryCategory, "初选")
        XCTAssertEqual(old.entrySummary, "已结束")
        XCTAssertEqual(old.action, "看结果")
        XCTAssertEqual(try campusCard("POLL", detail: "投票", state: "CLOSED", excerpt: deadline).entrySummary, "已结束")
        XCTAssertNil(try campusCard("POLL", detail: "投票", state: "CLOSED", excerpt: "已结束", link: .post(7)).entrySummary)
        for value in [nil, "", "已结束", "2月30日 00:00 截止", "1月1日 24:00 截止", "1月1日 08:61 截止", "未公开"] {
            XCTAssertNil(try campusCard("POLL", detail: "投票", state: "OPEN", excerpt: value).entrySummary)
        }
    }

    func testOnlyAnIdenticalSingleCampusPhotoCanReplaceItsOwnThumbnail() {
        let image = "/api/media/17/content"
        func card(_ kind: String, _ target: CampusLink = .entry(17), image: String,
                  state: String? = nil) -> CampusAttachment {
            CampusAttachment(kind:kind,title:"西区",url:target.attachmentURL,detail:nil,state:state,
                             coverUrl:image,priceCents:850)
        }
        for kind in ["DISH","CAT","PLACE"] {
            XCTAssertTrue(card(kind,image:image).sharesCampusPhoto([image]))
            XCTAssertFalse(card(kind,image:image,state:"UNAVAILABLE").sharesCampusPhoto([image]))
            XCTAssertFalse(card(kind,.post(17),image:image).sharesCampusPhoto([image]))
            XCTAssertFalse(card(kind,image:image).sharesCampusPhoto([]))
            XCTAssertFalse(card(kind,image:image).sharesCampusPhoto([image,image]))
            XCTAssertFalse(card(kind,image:image).sharesCampusPhoto([image+"?size=360"]))
            for other in [""," ","https://other.example"+image,"/api/media/0/content",image+"?key=123"] {
                XCTAssertFalse(card(kind,image:other).sharesCampusPhoto([other]))
            }
        }
        XCTAssertFalse(card("MARKET",.market(17),image:image).sharesCampusPhoto([image]))
        XCTAssertFalse(card("FILE",.resource(4,17),image:image).sharesCampusPhoto([image]))
        XCTAssertFalse(card("TOPIC",.discussion(4,17),image:image).sharesCampusPhoto([image]))
        XCTAssertFalse(card("POLL",image:image).sharesCampusPhoto([image]))
        XCTAssertEqual(card("DISH",image:image).action,"¥8.50")
    }

    func testCardURLWhitelist() {
        let good: [CampusLink] = [.market(51), .entry(18), .channel(10), .discussion(1,2), .resource(8,700),
                                  .guide("cet4"), .practice("software-1"), .post(55)]
        for item in good {
            let raw = item.attachmentURL.flatMap { URL(string: $0) }
            XCTAssertEqual(raw.flatMap { CampusLink(url: $0) }, item)
        }
        XCTAssertNil(CampusLink.resource(8,700).sharePath)
        for item in [CampusLink.tool("schedule"), .reviewReceipt(43), .meetings(18), .activity(2),
                     .resource(0,7), .guide("x?go"), .market(-1)] {
            XCTAssertNil(item.attachmentURL)
        }
    }

    func testPreviewAndUnavailable() throws {
        func read(_ wire: String) throws -> CampusAttachment {
            try JSONDecoder().decode(CampusAttachment.self, from: Data(wire.utf8))
        }
        let file = try read(#"{"kind":"FILE","url":"unipo://circle/5/file/24","title":"文稿","detail":"诗社"}"#)
        XCTAssertEqual(file.target, .resource(5,24))
        XCTAssertTrue(file.privateCircle)
        let limited = try read(#"{"kind":"CIRCLE","url":"unipo://circle/5","title":"诗社","state":"JOIN"}"#)
        XCTAssertEqual(limited.action, "去加入")
        XCTAssertEqual(limited.target, .channel(5))
        XCTAssertNil(try read(#"{"kind":"UNAVAILABLE","title":"不可见"}"#).target)
        XCTAssertNil(try read(#"{"kind":"POST","title":"海报","url":"unipo://market/1/meetings"}"#).target)
        XCTAssertEqual(CampusAttachment.price(5029), "¥50.29")
    }

    func testAllCardTypesShareOneOrderedMenuWithoutExposingTaskLinksOnTheWall() {
        let all = PostCardTarget.choices(includeTasks: true)
        let wall = PostCardTarget.choices(includeTasks: false)
        XCTAssertEqual(Set(all), Set(CardSection.allCases.map(PostCardTarget.site) + [.activity, .task]))
        XCTAssertEqual(all.count, 13)
        XCTAssertEqual(Set(all.map(\.title)).count, 13)
        XCTAssertEqual(wall, all.filter { $0 != .activity && $0 != .task })
        XCTAssertEqual(wall.count, 11)
        XCTAssertEqual(all.last, .task)
        XCTAssertEqual(PostCardTarget.Group.circles.choices(includeTasks: true),
                       [.site(.circle), .site(.discussion), .site(.file)])
    }

    func testAttachmentPagerPreservesShortPagesAndRefusesARepeatingCursorUntilRefresh() throws {
        let post = AttachmentChoice(link: .post(5), title: "校园 PO", line: "甲")
        let file = AttachmentChoice(link: .resource(5, 5), title: "文件", line: "乙")
        var pager = PostCardPager()
        try pager.apply(AttachmentChoices(items: [], cursor: "first", hasMore: true), after: nil)
        XCTAssertEqual(pager.cursor, "first")
        try pager.apply(AttachmentChoices(items: [post, post], cursor: "two", hasMore: true), after: "first")
        XCTAssertThrowsError(try pager.apply(AttachmentChoices(items: [file], cursor: "first", hasMore: true), after: "two"))
        XCTAssertEqual(pager.items, [post])
        XCTAssertNil(pager.cursor)
        XCTAssertTrue(pager.needsRefresh)
        XCTAssertThrowsError(try pager.apply(AttachmentChoices(items: [file], cursor: nil), after: "two"))
        try pager.apply(AttachmentChoices(items: [file, post], cursor: "first", hasMore: true), after: nil)
        XCTAssertFalse(pager.needsRefresh)
        try pager.apply(AttachmentChoices(items: [file, post], cursor: "unused", hasMore: false), after: "first")
        XCTAssertNil(pager.cursor)
        XCTAssertEqual(pager.items, [file, post])
    }

    func testAttachmentPagerRejectsMissingWhitespaceAndStaleContinuations() throws {
        for token: String? in [nil, "", "  \n"] {
            var pager = PostCardPager()
            XCTAssertThrowsError(try pager.apply(AttachmentChoices(items: [], cursor: token, hasMore: true), after: nil))
            XCTAssertTrue(pager.needsRefresh)
        }
        var pager = PostCardPager()
        try pager.apply(AttachmentChoices(items: [], cursor: "fresh", hasMore: true), after: nil)
        XCTAssertThrowsError(try pager.apply(AttachmentChoices(items: [], cursor: nil), after: "old"))
        XCTAssertEqual(pager.cursor, "fresh")
        XCTAssertFalse(pager.needsRefresh)
    }

    func testCardIsPartOfDraft() throws {
        let source = CampusLink.entry(55).attachmentURL
        let draft = ComposeDraft(board: "school", title: "", content: "", tags: [], images: [], link: nil, attachmentUrl: source)
        XCTAssertFalse(draft.isEmpty)
        let data = try JSONEncoder().encode(draft)
        XCTAssertEqual(try JSONDecoder().decode(ComposeDraft.self, from: data), draft)
        XCTAssertEqual(CardSection.allCases.count, 11)
    }
}
