import Foundation
import XCTest
@testable import UniPOCore

final class MessageOptionsTests: XCTestCase {
    func testPreferenceChangesDoNotResetOtherProfileFields() throws {
        let data = #"{"id":77,"preferUrgent":true,"goalTags":"留学","browserNotificationEnabled":true,"remindBeforeHours":18,"interestCategories":" 课程,长跑,,课程, "}"#
        let initial = try JSONDecoder().decode(MessageOptions.self, from: Data(data.utf8))
        XCTAssertEqual(initial.hours, 18)
        XCTAssertEqual(initial.interests, ["课程", "长跑"])
        var draft = initial
        draft.toggle("课程")
        draft.toggle(" 课程 ")
        draft.toggle("无效,组合")
        XCTAssertTrue(draft.changes(from: initial).isEmpty)
        draft.urgent = false
        let changes = draft.changes(from: initial)
        XCTAssertEqual(Array(changes.keys), ["preferUrgent"])
        XCTAssertEqual(changes["preferUrgent"] as? Bool, false)
        draft.toggle("摄影")
        XCTAssertEqual(draft.changes(from: initial)["interestCategories"] as? String, "长跑,课程,摄影")
    }

    func testPreferencesAreScopedAndAllowClearingAllInterests() throws {
        let data = #"{"id":8,"interestCategories":"长跑","remindBeforeHours":null}"#
        let initial = try JSONDecoder().decode(MessageOptions.self, from: Data(data.utf8))
        XCTAssertEqual(initial.hours, 24)
        var draft = initial
        draft.toggle("长跑")
        draft.email = true
        draft.important = true
        draft.sameMajor = true
        draft.hours = 6
        let changes = draft.changes(from: initial)
        XCTAssertEqual(changes["interestCategories"] as? String, "")
        XCTAssertEqual(changes["preferHighRisk"] as? Bool, true)
        XCTAssertEqual(changes["preferSameMajor"] as? Bool, true)
        XCTAssertEqual(changes["emailNotificationEnabled"] as? Bool, true)
        XCTAssertEqual(changes["remindBeforeHours"] as? Int, 6)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(changes))
        let other = try JSONDecoder().decode(MessageOptions.self, from: Data(#"{"id":9}"#.utf8))
        XCTAssertTrue(draft.changes(from: other).isEmpty)
    }
}
