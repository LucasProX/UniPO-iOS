import Foundation
import XCTest
@testable import UniPOCore

final class ChannelDocumentTests: XCTestCase {
    func testUploaderCanOnlyReviewConversationsAboutTheirExactResource() throws {
        func row(id: Int64 = 87, circle: Int64 = 4, author: Int64 = 3,
                 uid: String = "uploader", title: String = "线代复习", delete: Bool = false) -> ChannelFile {
            ChannelFile(favorite:false,id:id,circleId:circle,
                        author:CampusPerson(id:author,uid:uid,nickname:"同学",avatarUrl:nil),
                        title:title,description:nil,fileName:"note.pdf",contentType:"application/pdf",
                        sizeBytes:20,canDelete:delete,createdAt:"2026-12-25T12:30:00+08:00")
        }
        let owner = try XCTUnwrap(ChannelFileContact(file:row(),viewer:3))
        XCTAssertEqual(owner.label,"查看文件咨询")
        XCTAssertNil(owner.inquiry)
        XCTAssertEqual(owner.inbox,.resource(87))
        XCTAssertNotEqual(owner.inbox,.topic(87))
        XCTAssertEqual(owner,ChannelFileContact(file:row(delete:true),viewer:3))
        let other = try XCTUnwrap(ChannelFileContact(file:row(delete:true),viewer:7))
        XCTAssertEqual(other.label,"咨询上传者")
        XCTAssertNil(other.inbox)
        XCTAssertEqual(other.inquiry?.source,.resource(87))
        XCTAssertEqual(other.inquiry?.authorID,3)
        for changed in [row(id:88),row(circle:5),row(author:8),row(uid:"replacement")] {
            XCTAssertNotEqual(owner,ChannelFileContact(file:changed,viewer:3))
            XCTAssertNotEqual(other,ChannelFileContact(file:changed,viewer:7))
        }
        for invalid in [row(id:0),row(circle:0),row(author:0),row(title:" \n ")] {
            XCTAssertNil(ChannelFileContact(file:invalid,viewer:3))
            XCTAssertNil(ChannelFileContact(file:invalid,viewer:7))
        }
        XCTAssertNil(ChannelFileContact(file:row(),viewer:0))
        XCTAssertNil(ChannelFileContact(file:row(),viewer:nil))
    }

    func testLongNoteIsLosslessIncludingEmojiBlankLinesAndCRLF() {
        let text = String(repeating:"👩🏾‍🎓🇨🇳课堂笔记\r\n\r\n",count:15000) + "最后一页是参考文献"
        let pages = ChannelTextPage.pages(text)
        XCTAssertEqual(pages.map(\.raw).joined(),text)
        XCTAssertEqual(pages.map(\.id),Array(pages.indices))
        XCTAssertTrue(pages.allSatisfy { !$0.raw.isEmpty && $0.raw.count <= 2200 })
        XCTAssertEqual(pages.last?.reading.last,.text("最后一页是参考文献"))
        let emoji = String(repeating:"👩🏾‍🎓",count:27)
        XCTAssertEqual(ChannelTextPage.pages(emoji,limit:8).map { $0.raw.count },[8,8,8,3])
    }
    func testMarkdownReadingKeepsCodeAcrossPagesAndTreatsExternalContentAsText() {
        let fence = String(repeating:"\u{60}",count:3)
        let text = "# 大纲\n- 背景\n> 复习\n\(fence)\n# 不是标题\n- 不是列表\n\(fence)\n![图片](https://example.invalid)"
        let pages = ChannelTextPage.pages(text,limit:13)
        XCTAssertEqual(pages.flatMap(\.reading).prefix(5),[.heading(1,"大纲"),.bullet("背景"),.quote("复习"),
                                                            .code("# 不是标题"),.code("- 不是列表")])
        XCTAssertEqual(ChannelTextPage.pages(text).first?.reading.last,.text("![图片](https://example.invalid)"))
        XCTAssertEqual(ChannelTextPage.pages("12345678# 续行",limit:8).last?.reading.first,.text("# 续行"))
    }
    func testNoteNamingAndFormatValidation() throws {
        XCTAssertEqual(ChannelDocument.noteName(" 复习..笔记.md "), "复习.笔记.md")
        XCTAssertEqual(ChannelDocument.noteName("考试/资料:最新"), "考试_资料_最新.md")
        XCTAssertEqual(ChannelDocument.noteName(" ... "), "圈内笔记.md")
        XCTAssertEqual(try ChannelDocument.validate(name:"资料.MD",bytes:Data("# 周五\n".utf8)),"text/markdown")
        XCTAssertEqual(try ChannelDocument.validate(name:"课本.pdf",bytes:Data("%PDF-1.7\n%%EOF".utf8)),"application/pdf")
        for (name,data) in [("a.txt",Data([0xff])),("课本.pdf",Data("%PDF-xyz\n%%EOF".utf8)),
                            ("课本.txt",Data("冒充\u{7F}文本".utf8)),("课本\u{202E}.md",Data("hey".utf8)),
                            ("课本.pdf",Data("# 周五\n".utf8)),("../笔记.md",Data("hey".utf8))] {
            XCTAssertThrowsError(try ChannelDocument.validate(name:name,bytes:data))
        }
    }
}
