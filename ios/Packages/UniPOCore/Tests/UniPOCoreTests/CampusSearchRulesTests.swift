import XCTest
@testable import UniPOCore

final class CampusSearchRulesTests: XCTestCase {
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
