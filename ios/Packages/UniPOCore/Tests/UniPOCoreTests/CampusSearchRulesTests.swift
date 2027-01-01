import Foundation
import XCTest
@testable import UniPOCore

final class CampusSearchRulesTests: XCTestCase {
    @MainActor func testHistoryIsScopedToTheAccountSchoolAndServiceAndKeepsTheExplicitScope() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = PrivateNotebook(folder: folder)
        let owner = PrivateNotebook.Space(owner: 7, school: 2)
        for number in 1...15 {
            let query = try XCTUnwrap(CampusSearchRecord(text: "PDF \(number)", scope: "guides"))
            _ = try CampusSearchRecord.update(in: owner, using: notes) { query.recording(in: $0) }
        }
        let repeatQuery = try XCTUnwrap(CampusSearchRecord(text: " ｐｄｆ 12 ", scope: "all"))
        let current = try CampusSearchRecord.update(in: owner, using: notes) { repeatQuery.recording(in: $0) }
        XCTAssertEqual(current.count, 12)
        XCTAssertEqual(current.first, repeatQuery)
        XCTAssertEqual(current.last?.text, "PDF 4")
        XCTAssertEqual(try CampusSearchRecord.recent(in: owner, using: notes), current)
        for other in [PrivateNotebook.Space(owner: 7, school: 3), .init(owner: 8, school: 2),
                      .init(owner: 7, school: 2, server: try XCTUnwrap(URL(string: "https://other.invalid/")))] {
            XCTAssertTrue(try CampusSearchRecord.recent(in: other, using: notes).isEmpty)
        }
        XCTAssertThrowsError(try CampusSearchRecord.update(in: .init(owner: 0, school: 2), using: notes) { _ in [repeatQuery] })
        XCTAssertNil(CampusSearchRecord(text: " ", scope: "all"))
        XCTAssertNil(CampusSearchRecord(text: "a", scope: "posts"))
        XCTAssertNil(CampusSearchRecord(text: "工具", scope: "invalid"))
        _ = try CampusSearchRecord.update(in: owner, using: notes) { _ in [] }
        XCTAssertTrue(try notes.ids(space: owner, shelf: .campusSearch).isEmpty)
    }

    func testQuestionUsesPublicTopicOrNothingUntilReady() {
        let text = "计算机大一可以报四级吗"
        let question = GuideQuestion(text)
        XCTAssertNil(CampusSearchRules.publicTerm(text, question: question, subject: nil))
        XCTAssertNil(CampusSearchRules.publicTerm(text, question: question, subject: " "))
        XCTAssertEqual("四级", CampusSearchRules.publicTerm(text, question: question, subject: " 四级 "))
        XCTAssertNil(CampusSearchRules.publicTerm("计算机专业大一该学什么",
            question: GuideQuestion("计算机专业大一该学什么"), subject: nil))
        XCTAssertEqual("相机", CampusSearchRules.publicTerm(" 相机 ", question: GuideQuestion("相机"), subject: nil))
    }

    func testPublicSearchLimitsDoNotRejectSingleCharacterMarketTerms() {
        XCTAssertNil(CampusSearchRules.fullText("猫"))
        XCTAssertEqual("猫", CampusSearchRules.campusTerm("猫"))
        XCTAssertNil(CampusSearchRules.fullText("🍎"))
        XCTAssertEqual("四级 通知", CampusSearchRules.fullText(" \"四级\"  \n通知 "))
        let forty = String(repeating: "🍎", count: 40)
        XCTAssertEqual(forty, CampusSearchRules.fullText(forty))
        XCTAssertNil(CampusSearchRules.fullText(forty + "书"))
        XCTAssertNil(CampusSearchRules.campusTerm(forty))
        XCTAssertNil(CampusSearchRules.campusTerm("校园\u{0000}通知"))
        XCTAssertNotNil(CampusSearchRules.campusTerm(String(repeating: "🍎", count: 30)))
    }

    func testLocalMatchesAreInsensitiveToCaseAndWidth() {
        XCTAssertTrue(CampusSearchRules.matches("ＰＤＦ 合并", name: "PDF 整理", keywords: "选页 合并"))
        XCTAssertTrue(CampusSearchRules.matches("图片转pdf", name: "图片转 PDF", keywords: "照片"))
        XCTAssertFalse(CampusSearchRules.matches(" ", name: "PDF", keywords: ""))
        XCTAssertFalse(CampusSearchRules.matches("摄影", name: "课程表", keywords: "单双周"))
    }

    func testTheFirstTwoExamplesAreSharedWithAndroid() {
        let first = CampusSearchRules.examples(alternate: false)
        let other = CampusSearchRules.examples(alternate: true)
        XCTAssertEqual(first, ["四级和普通话先考哪个", "计算机实习什么时候开始"])
        XCTAssertEqual(Set(first + other), Set(GuideQuestion.examples))
        XCTAssertEqual(other.count, 2)
    }
}
