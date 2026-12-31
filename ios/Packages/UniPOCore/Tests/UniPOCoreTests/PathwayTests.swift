import XCTest
@testable import UniPOCore

final class PathwayTests: XCTestCase {
    private func map(goal: String) throws -> PathwayMap {
        let json = """
        {"school":"本校","goal":"\(goal)","editor":false,"topics":[
          {"id":"cet4","title":"英语四级","groupName":"证书","value":"考试","audience":"学生","timing":"核对公告",
            "tradeoff":"按需","reference":"教务处","priority":"NORMAL","reason":"核对资格","steps":["查看通知"],
            "startYear":1,"endYear":3,"version":1},
          {"id":"teacher","title":"教师资格考试","groupName":"证书","value":"考试","audience":"学生","timing":"核对公告",
            "tradeoff":"按需","reference":"教务处","priority":"HIGH","reason":"核对资格","steps":["查看通知"],
            "startYear":2,"endYear":4,"version":1}
        ]}
        """
        return try JSONDecoder().decode(PathwayMap.self, from: Data(json.utf8))
    }

    func testGoalsCanBeCombinedAndCleared() throws {
        XCTAssertEqual(try map(goal: "EXPLORE").selecting(.work), [.work])
        XCTAssertEqual(try map(goal: "WORK,TEACH").selecting(.work), [.teach])
        XCTAssertEqual(try map(goal: "WORK").selecting(.work), [.explore])
        XCTAssertEqual(try map(goal: "WORK,TEACH").selecting(.explore), [.explore])
    }

    func testYearWindowPriorityAndSearchDoNotImplyEligibility() throws {
        let result = try map(goal: "TEACH")
        XCTAssertNil(result.studyYear)
        XCTAssertEqual(result.topics(for: 1).map(\.id), ["cet4"])
        XCTAssertEqual(result.topics(for: 2).map(\.id), ["teacher", "cet4"])
        XCTAssertTrue(result.topics[0].matches("四六级"))
        XCTAssertTrue(result.topics[1].matches("教资"))
        XCTAssertTrue(result.topics[1].matches("查看通知"))
        XCTAssertNil(result.topics[0].rule)
    }

    func testStoryExcerptsPreserveStepsAndIgnoreBlankLines() {
        XCTAssertEqual(PathwayStory.excerpts(" 行动 · 读通知 \r\n\n结果 · 预约成功"), ["行动 · 读通知", "结果 · 预约成功"])
    }
}
