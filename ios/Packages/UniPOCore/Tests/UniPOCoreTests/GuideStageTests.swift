import XCTest
@testable import UniPOCore

final class GuideStageTests:XCTestCase {
    private func map(major:String = "计算机科学与技术",goal:String = "EXPLORE",
                     omit:Set<String> = [],restricted:String = "",urgent:String = "",planned:Bool = true,
                     priorities:[String:String] = [:],reminders:[String:String] = [:],studyYear:Int = 1) -> PathwayMap {
        let topics = ["cet4","curriculum","coding","technical","teacher","mandarin","internship",
                      "grad","resume","graduation","career"].map { id in
            let rule:PathwayRule? = id == restricted || id == urgent || priorities[id] != nil ? PathwayRule(id:9,scope:"SCHOOL",
                eligibility:id == restricted ? "INELIGIBLE" : "ELIGIBLE",priority:priorities[id] ?? "HIGH",sourceName:"示例",
                sourceUrl:"https://example.org",excerpt:"核对",expiresAt:"2027-01-09T10:00:00+08:00",
                reviewedAt:"2026-12-30T10:00:00+08:00",entryYear:nil,version:1,
                deadlineAt:id == urgent || id == restricted ? "2027-01-02T10:00:00+08:00" : nil,active:true) : nil
            let plan = PathwayPlan(version:1,favorite:true,sourceChanged:false,state:omit.contains(id) ? "SKIPPED" : "PLANNED",
                                   stepNote:"个人步骤",remindAt:reminders[id],remindedAt:nil,completedAt:nil,storyId:nil,
                                   storyState:nil,storyTitle:nil)
            let start = ["graduation","career"].contains(id) ? 3 :
                ["teacher","internship","grad","resume"].contains(id) ? 2 : 1
            return PathwayTopic(id:id,title:id,groupName:"指南",value:"作用",audience:"同学",timing:"学期",
                         tradeoff:"时间",reference:"原文",priority:priorities[id] ?? "NORMAL",reason:"方向",steps:["先查指南"],
                         startYear:start,endYear:4,version:1,sourceUrl:nil,rule:rule,plan:planned || reminders[id] != nil ? plan : nil)
        }
        return PathwayMap(school:"本校",college:nil,major:major,entryYear:2026,studyYear:studyYear,
                          goal:goal,editor:false,majorEditor:false,topics:topics)
    }

    func testFourYearsPreviewTheExistingCatalogWithoutChangingPlans() throws {
        let data = map()
        let stages = (1...4).compactMap { data.stageGuide(year:$0) }
        XCTAssertEqual(stages.count,4)
        XCTAssertEqual(stages.compactMap { $0.picks.first?.id },["cet4","technical","internship","graduation"])
        XCTAssertEqual(stages.first?.preview,false)
        XCTAssertTrue(stages.dropFirst().allSatisfy(\.preview))
        let current = try XCTUnwrap(stages.first?.picks.first)
        XCTAssertEqual(current.stageStep(preview:false),"个人步骤")
        XCTAssertEqual(current.stageStep(preview:true),"先查指南")
        XCTAssertEqual(data.studyYear,1)
        XCTAssertEqual(current.plan?.state,"PLANNED")
        XCTAssertNil(data.stageGuide(year:0))
    }

    func testOnlyCurrentConfirmedDeadlinesCanLeadTheStage() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-12-31T10:00:00+08:00"))
        let data = map(major:"英语（师范）",goal:"TEACH",omit:["mandarin","coding"],restricted:"cet4",urgent:"curriculum")
        let stage = try XCTUnwrap(data.stageGuide(year:1,now:now))
        XCTAssertEqual(stage.picks.first?.id,"curriculum")
        XCTAssertTrue(stage.keys.intersection(["mandarin","coding","cet4"]).isEmpty)
        XCTAssertEqual(data.stageGuide(year:3,now:now)?.picks.first?.id,"teacher")
        let expired = now.addingTimeInterval(3*86400)
        XCTAssertEqual(data.stageGuide(year:1,now:expired)?.picks.first?.id,"cet4")
        let first = try XCTUnwrap(stage.picks.first)
        XCTAssertEqual(first.stageReason(preview:false,now:now),"方向")
        XCTAssertEqual(first.stageReason(preview:true,now:now),"作用")
        XCTAssertEqual(first.stageReason(preview:false,now:expired),"作用")
        XCTAssertEqual(first.stageStep(preview:false,now:expired),"先查指南")
    }

    func testPlansDeadlinesAndCurrentSchoolPrioritiesComeBeforeGradeDefaults() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-12-31T10:00:00+08:00"))
        let priority = ["cet4":"LOW","mandarin":"HIGH"]
        let fresh = map(planned:false,priorities:priority)
        XCTAssertEqual(fresh.stageGuide(year:1,now:now)?.picks.map(\.id),["mandarin","curriculum","coding"])
        let expiry = try XCTUnwrap(BulletinDraft.parse("2027-01-09T10:00:00+08:00"))
        XCTAssertEqual(fresh.stageGuide(year:1,now:expiry)?.picks.map(\.id),["cet4","curriculum","coding"])
        let preview = map(planned:false,priorities:priority,studyYear:2)
        XCTAssertEqual(preview.stageGuide(year:1,now:now)?.picks.map(\.id),["cet4","curriculum","coding"])
        let other = map(restricted:"cet4",planned:false,studyYear:2)
        XCTAssertEqual(other.stageGuide(year:1,now:now)?.picks.first?.id,"cet4")
        let reminders = ["coding":"2027-01-02T11:00:00+08:00","cet4":"2027-01-02T04:00:00Z"]
        let queue = map(urgent:"curriculum",planned:false,priorities:priority,reminders:reminders)
        XCTAssertEqual(queue.stageGuide(year:1,now:now)?.picks.map(\.id),["curriculum","coding","cet4"])
    }

    func testProgramHintsHonorAnExplicitTeachingGoalAndANegatedProgram() {
        XCTAssertFalse(map(major:"英语（非 师范）",planned:false).stageGuide(year:1)?.keys.contains("mandarin") ?? true)
        XCTAssertEqual(map(major:"英语（非师范）",goal:"TEACH",planned:false).stageGuide(year:2)?.picks.first?.id,"teacher")
        XCTAssertEqual(map(major:"人工智能",planned:false).stageGuide(year:2)?.picks.first?.id,"technical")
    }

    func testActionDestinationUsesOnlyTheCurrentStudentsLiveEvidence() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-12-31T10:00:00+08:00"))
        let normal = map()
        let pending = try XCTUnwrap(normal.topics.first { $0.id == "cet4" })
        XCTAssertEqual(pending.nextGuideAction(preview: false, now: now), .check)
        XCTAssertEqual(pending.nextGuideAction(preview: true, now: now), .steps)
        let confirmed = try XCTUnwrap(map(urgent: "cet4").topics.first { $0.id == "cet4" })
        XCTAssertEqual(confirmed.nextGuideAction(preview: false, now: now), .plan)
        let deadline = try XCTUnwrap(BulletinDraft.parse("2027-01-02T10:00:00+08:00"))
        XCTAssertEqual(confirmed.nextGuideAction(preview: false, now: deadline), .check)
        let rule = try XCTUnwrap(confirmed.rule)
        XCTAssertFalse(rule.guideDeadlinePassed(at: now))
        XCTAssertTrue(rule.guideDeadlinePassed(at: deadline))
        XCTAssertEqual(confirmed.guideSummary(preview: false, planned: true, now: now), "个人步骤")
        XCTAssertEqual(confirmed.guideSummary(preview: true, planned: true, now: now), "作用")
        XCTAssertEqual(confirmed.guideSummary(preview: false, planned: true, now: deadline), "作用")
        let restricted = try XCTUnwrap(map(restricted: "cet4").topics.first { $0.id == "cet4" })
        XCTAssertEqual(restricted.nextGuideAction(preview: false, now: now), .source)
        XCTAssertEqual(restricted.nextGuideAction(preview: true, now: now), .steps)
        let practice = try XCTUnwrap(normal.topics.first { $0.id == "internship" })
        XCTAssertEqual(practice.nextGuideAction(preview: false, now: now), .plan)
        XCTAssertEqual(practice.nextGuideAction(preview: true, now: now), .steps)
        XCTAssertEqual(practice.guidePriority(preview:true), "计划中")
        let unsaved = try XCTUnwrap(map(planned:false).topics.first { $0.id == "internship" })
        XCTAssertNil(unsaved.guidePriority(preview:true))
        XCTAssertEqual(unsaved.guidePriority(preview:false), "按需了解")
    }
}
