import Foundation
import XCTest
@testable import UniPOCore

final class StoryDraftTests: XCTestCase {
    func testUnenrolledAndOutOfRangeYearsRequireManualSelection() throws {
        func year(_ entry:Int?,_ study:Int?) -> Int {
            PathwayMap(school:"试点",college:nil,major:nil,entryYear:entry,studyYear:study,goal:"",editor:false,
                       majorEditor:nil,topics:[]).draftYear
        }
        XCTAssertEqual(year(nil,4),0)
        XCTAssertEqual(year(0,4),0)
        XCTAssertEqual(year(2027,nil),0)
        XCTAssertEqual(year(2021,nil),0)
        for valid in 1...4 { XCTAssertEqual(year(2026,valid),valid) }
        for value in [-1,0,5,40] {
            var question = StoryDraft(topic:"cet4",question:true,year:value)
            question.title = "四级"
            question.content = "报名要求在哪里看？"
            XCTAssertEqual(question.year,0)
            XCTAssertFalse(question.canPost)
            question.year = 2
            XCTAssertTrue(question.canPost)
        }
    }

    @MainActor func testChangedSchoolAndLateReceiptPreserveManualYearAndNewestDraft() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let notebook = PrivateNotebook(folder:folder)
        let a = PrivateNotebook.Space(owner:9,school:4), b = PrivateNotebook.Space(owner:9,school:5)
        var first = StoryDraft(topic:"cet4",question:true,year:0)
        first.year = 3
        first.title = "甲校四级"
        first.content = "如何报名？"
        let sent = try XCTUnwrap(first.persist(space:a,notes:notebook,previous:nil))
        XCTAssertTrue(try StoryDraft.entries(b,notes:notebook).isEmpty)
        var second = StoryDraft(topic:"cet4",question:true,year:0)
        second.title = "乙校四级"
        _ = try second.persist(space:b,notes:notebook,previous:nil)
        var restored = try XCTUnwrap(StoryDraft.entries(a,notes:notebook).first?.value)
        XCTAssertEqual(restored.year,3)
        restored.title = "甲校六级"
        _ = try restored.persist(space:a,notes:notebook,previous:sent)
        XCTAssertThrowsError(try notebook.remove(sent,space:a,shelf:.experiences))
        XCTAssertEqual(try StoryDraft.entries(a,notes:notebook).first?.value.title,"甲校六级")
        XCTAssertEqual(try StoryDraft.entries(b,notes:notebook).first?.value.title,"乙校四级")
    }

    func testFilteredTimelineRetainsCursor() {
        let query = StorySelection.solved.query(sameMajor:true,year:3,cursor:"2026-05-01~62")
        XCTAssertEqual(query.map(\.name),["sameMajor","mode","year","cursor"])
        XCTAssertEqual(query.compactMap(\.value),["true","solved","3","2026-05-01~62"])
        XCTAssertEqual(StorySelection.all.query(sameMajor:false,year:0,cursor:nil).count,2)
    }

    func testSourceAlertAndPriorVersion() throws {
        let basic = #"{"version":1,"favorite":false,"state":"PLANNED","sourceChanged":false,"stepNote":"读公告"}"#
        let legacy = try JSONDecoder().decode(PathwayPlan.self,from:Data(basic.utf8))
        XCTAssertNil(legacy.sourceAlert)
        let updated = basic.dropLast() + #","storyState":"UNAVAILABLE"}"#
        let value = try JSONDecoder().decode(PathwayPlan.self,from:Data(updated.utf8))
        XCTAssertEqual(value.stepNote,"读公告")
        XCTAssertNotNil(value.sourceAlert)
        XCTAssertNil(value.storyId)
    }

    func testContributionIdentityAndText() {
        var draft = StoryDraft(topic:"cet4",question:false,year:2)
        draft.title = "校内资格"
        draft.content = "先看本校通知"
        draft.obstacle = "没有当期的公告"
        draft.audience = "新生"
        XCTAssertTrue(draft.canPost)
        XCTAssertEqual(draft.postText,"行动 · 先看本校通知\n卡点 · 没有当期的公告\n适合谁 · 新生")
        XCTAssertEqual(draft.intent,draft.prepared(after:draft).intent)
        var edit = draft
        edit.obstacle = ""
        XCTAssertNotEqual(draft.intent,edit.prepared(after:draft).intent)
        edit.title = String(repeating:"字",count:101)
        XCTAssertFalse(edit.canPost)
    }

    @MainActor func testSeparateStoresAndStaleWrite() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let notes = PrivateNotebook(folder:dir)
        let scope = PrivateNotebook.Space(owner:1,school:2)
        var story = StoryDraft(topic:"coding",question:false,year:2)
        story.content = "先写测试"
        let value = try XCTUnwrap(story.persist(space:scope,notes:notes,previous:nil))
        var question = StoryDraft(topic:"coding",question:true,year:1)
        question.content = "新手怎么开始？"
        XCTAssertNotNil(try question.persist(space:scope,notes:notes,previous:nil))
        XCTAssertThrowsError(try question.persist(space:scope,notes:notes,previous:value))
        XCTAssertEqual(try StoryDraft.entries(scope,notes:notes).count,2)
        XCTAssertEqual(try StoryDraft.entries(.init(owner:1,school:8),notes:notes).count,0)
        XCTAssertEqual(try StoryDraft.entries(.init(owner:7,school:2),notes:notes).count,0)
        story.title = "题目"
        let next = try XCTUnwrap(story.persist(space:scope,notes:notes,previous:value))
        XCTAssertNotEqual(next.value.intent,value.value.intent)
        XCTAssertThrowsError(try story.persist(space:scope,notes:notes,previous:value))
        XCTAssertThrowsError(try story.persist(space:scope,notes:notes,previous:nil))
        story.title = ""
        story.content = ""
        let erased = try story.persist(space:scope,notes:notes,previous:next)
        XCTAssertNil(erased)
        XCTAssertEqual(try StoryDraft.entries(scope,notes:notes).count,1)
        try notes.eraseAccount(owner:1)
        XCTAssertTrue(try StoryDraft.entries(scope,notes:notes).isEmpty)
    }
}
