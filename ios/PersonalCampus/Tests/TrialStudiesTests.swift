import Foundation
import XCTest
@testable import UniPOCore

final class TrialStudiesTests: XCTestCase {
    private func load<T: Decodable>(_ type: T.Type, _ campus: TrialCampus, _ session: AuthSession,
                                    _ path: String, _ method: String = "GET", _ body: TrialRow = [:],
                                    _ params: [String: String] = [:]) throws -> T {
        let query = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try campus.perform(TrialRequest(path, method, query, body), token: session.token)
    }

    func testFirstTimetableIsCurrentAndOnlyForKnownTrialStudents() throws {
        let students = TrialCampus(directory: nil).roster()
        let local = TrialEnvironment.localURL
        let online = try XCTUnwrap(URL(string: "https://school.example.org/api/v1"))
        XCTAssertNil(try TrialTimetable.initial(owner: 1, endpoint: online, students: students))
        XCTAssertNil(try TrialTimetable.initial(owner: nil, endpoint: local, students: students))
        XCTAssertNil(try TrialTimetable.initial(owner: 99, endpoint: local, students: students))
        XCTAssertNil(try TrialTimetable.initial(owner: 500, endpoint: local, students: students))
        XCTAssertNotEqual(TrialTimetable.firstVisitKey(owner: 1, endpoint: local),
                          TrialTimetable.firstVisitKey(owner: 2, endpoint: local))
        for day in ["2026-01-31", "2026-02-01", "2026-08-31", "2026-09-01", "2026-12-30"] {
            let now = try XCTUnwrap(StudyClock.date(day))
            let timetable = try XCTUnwrap(try TrialTimetable.initial(owner: 1, endpoint: local,
                                                                     students: students, now: now))
            try timetable.validate()
            let term = timetable.current
            XCTAssertTrue(term.name.contains("青岚大学"))
            XCTAssertNil(term.outsideTermLabel(now))
            let lessons = term.lessons(week: term.week(now))
            XCTAssertEqual(lessons.count, 10)
            XCTAssertEqual(Set(lessons.map { $0.course.day }), Set(1...5))
            XCTAssertTrue(lessons.allSatisfy { $0.course.lead < 0 })
            XCTAssertTrue(lessons.contains { $0.course.name == "中国近现代史纲要" })
            XCTAssertTrue(lessons.contains { $0.course.name == "计算机科学与技术导论" })
            let other = try XCTUnwrap(try TrialTimetable.initial(owner: 2, endpoint: local,
                                                                 students: students, now: now))
            XCTAssertNotEqual(term.id, other.current.id)
            XCTAssertTrue(other.current.courses.contains { $0.name == "视觉传达设计基础" })
        }
    }

    func testMilestonesEarnAndRevokeTitleWithoutDoubleCounting() throws {
        let c = TrialCampus(directory: nil)
        let session = try c.activate(99)
        let start = try load(AchievementView.self, c, session, "achievements/me")
        XCTAssertEqual(start.completedTasks, 0)
        XCTAssertEqual(start.stages.count, 5)
        XCTAssertEqual(start.totalTasks, 12)
        let task = try load(AchievementTaskDetail.self, c, session, "achievements/tasks/1")
        XCTAssertFalse(task.steps.isEmpty)
        XCTAssertEqual(task.sourceType, "PLATFORM")
        let badge = try XCTUnwrap(task.badge)
        let form: TrialRow = ["badgeCode": badge.code]
        XCTAssertThrowsError(try load(AchievementView.self, c, session, "achievements/title", "PUT", form))
        for _ in 0..<2 {
            let result = try load(AchievementView.self, c, session, "achievements/tasks/1/complete", "POST")
            XCTAssertEqual(result.xp, start.xp + task.xp)
            XCTAssertEqual(result.completedTasks, 1)
        }
        let titled = try load(AchievementView.self, c, session, "achievements/title", "PUT", form)
        XCTAssertEqual(titled.title?.code, badge.code)
        let undo = try load(AchievementView.self, c, session, "achievements/tasks/1/complete", "DELETE")
        XCTAssertEqual(undo.xp, start.xp)
        XCTAssertNil(undo.title)
        XCTAssertFalse(undo.badges.contains(where: \.earned))
    }

    func testSemesterAndArchiveFollowPrivateTasksAndSessionChanges() throws {
        let c = TrialCampus(directory: nil)
        let one = try c.activate(1)
        let current = try load(TermPlan.self, c, one, "growth/term-plan")
        XCTAssertTrue(current.current)
        XCTAssertNotNil(current.officialStage)
        let next = try XCTUnwrap(current.nextTermStart)
        let following = try load(TermPlan.self, c, one, "growth/term-plan", "GET", [:], ["termStart": next])
        XCTAssertEqual(following.previousTermStart, current.termStart)
        let added = try load(PersonalTask.self, c, one, "growth/tasks", "POST", ["title": "整理课程项目", "note": "附图片"])
        let path = "growth/tasks/\(added.id)"
        let edited = try load(PersonalTask.self, c, one, path, "PUT", ["title": "核对项目说明"])
        XCTAssertNil(edited.note)
        XCTAssertTrue(try load(PersonalTask.self, c, one, path + "/complete", "POST").completed)
        let updated = try load(TermPlan.self, c, one, "growth/term-plan")
        XCTAssertEqual(updated.summary.done, current.summary.done + 1)
        XCTAssertEqual(updated.summary.total, current.summary.total + 1)
        let archive = try load(GrowthArchive.self, c, one, "growth/archive")
        XCTAssertTrue(archive.terms.contains { $0.current && $0.personalCompleted > 0 })
        let two = try c.activate(2)
        XCTAssertThrowsError(try load(PersonalTask.self, c, two, path, "DELETE"))
        let again = try c.activate(1)
        XCTAssertThrowsError(try load(PersonalTask.self, c, one, path, "DELETE"))
        XCTAssertTrue(try load(PersonalTask.self, c, again, path, "DELETE").completed)
    }

    func testPracticeConflictsJournalVersionsAndPersistence() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unipo-study-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = TrialCampus(directory: folder)
        let account = try c.activate(99)
        let prefix = "pathways/journey"
        let catalog = try load(StudyCatalog.self, c, account, prefix + "/catalog")
        XCTAssertTrue(catalog.tracks.contains { $0.id == "software" })
        let work = try load(StudyWorkspace.self, c, account, prefix)
        XCTAssertTrue(work.recent.isEmpty)
        let preferences: TrialRow = ["version": 0, "focus": "software", "timeBand": "EVENING", "weeklyMinutes": 90, "weekdayMask": 127]
        XCTAssertEqual(try load(StudyPreferences.self, c, account, prefix + "/preferences", "PUT", preferences).version, 1)
        let active: TrialRow = ["version": 0, "state": "ACTIVE", "startsAt": c.iso(7200), "durationMinutes": 30, "remindBefore": 10]
        let step = try load(StudyProgress.self, c, account, prefix + "/steps/software-1", "PUT", active)
        XCTAssertNotNil(step.remindAt)
        XCTAssertThrowsError(try load(StudyProgress.self, c, account, prefix + "/steps/software-2", "PUT", active))
        let done: TrialRow = ["version": step.version, "state": "DONE", "durationMinutes": 30, "outcome": "第一个版本"]
        XCTAssertNotNil(try load(StudyProgress.self, c, account, prefix + "/steps/software-1", "PUT", done).completedAt)
        let dayPath = prefix + "/records/software-1/" + work.today
        let record = try load(StudyRecord.self, c, account, dayPath, "PUT", ["version": 0, "minutes": 30, "note": "整理使用说明"])
        XCTAssertThrowsError(try load(StudyRecord.self, c, account, dayPath, "PUT", ["version": 0, "minutes": 45, "note": "旧副本"]))
        let restored = TrialCampus(directory: folder)
        let session = try restored.activate(99)
        let after = try load(StudyWorkspace.self, restored, session, prefix)
        XCTAssertEqual(after.preferences.focus, "software")
        XCTAssertEqual(after.completed.first?.id, "software-1")
        XCTAssertEqual(after.thisWeek.reduce(0, +), 30)
        XCTAssertEqual(try load(StudyPage.self, restored, session, prefix + "/records").items.first?.id, record.id)
        XCTAssertTrue(try load(Bool.self, restored, session, dayPath, "DELETE", [:], ["version": String(record.version)]))
        XCTAssertTrue(try load(StudyWorkspace.self, restored, session, prefix).recent.isEmpty)
        let empty = try load(StudyRecord.self, restored, session, dayPath)
        XCTAssertGreaterThan(empty.version, record.version)
        XCTAssertEqual(empty.minutes, 0)
    }

    func testStoryPostsAndPlanVisibilityUseSameAccountAndSchool() throws {
        let c = TrialCampus(directory: nil)
        let one = try c.activate(1)
        let map = try load(PathwayMap.self, c, one, "pathways")
        XCTAssertEqual(map.school, "青岚大学")
        XCTAssertFalse(map.editor)
        XCTAssertEqual(map.topics.first(where: { $0.id == "cet4" })?.rule?.eligibility, "INELIGIBLE")
        XCTAssertEqual(try load(PathwayMap.self, c, one, "pathways/goal", "PUT", ["goal": "WORK,POSTGRAD"]).directions.count, 2)
        let open = try load(PathwayTimeline.self, c, one, "pathways/cet4/stories", "GET", [:], ["mode": "open"])
        XCTAssertTrue(open.items.contains { $0.post.id == 110 && $0.kind == "QUESTION" })
        let path = "pathways/coding/stories"
        var body: TrialRow = ["title": "我做的第一份小工具", "content": "记录从选题到同学试用的过程。", "requestKey": UUID().uuidString,
                              "kind": "EXPERIENCE", "happened": StudyClock.day(Date()), "studyYear": 1, "expectedSchoolId": 1]
        let posted = try load(PathwayStory.self, c, one, path, "POST", body)
        XCTAssertEqual(try load(PathwayStory.self, c, one, path, "POST", body).id, posted.id)
        XCTAssertEqual(c.visiblePost(posted.id)?.localText("guide"), "coding")
        body["expectedSchoolId"] = 2
        XCTAssertThrowsError(try load(PathwayStory.self, c, one, path, "POST", body))
        let two = try c.activate(2)
        let request: TrialRow = ["action": "PLAN", "version": 0, "storyId": posted.id, "stepNote": "试试把项目讲给同学听"]
        let planned = try load(PathwayMap.self, c, two, "pathways/coding/plan", "PUT", request)
        XCTAssertEqual(planned.topics.first(where: { $0.id == "coding" })?.plan?.storyState, "ACTIVE")
        XCTAssertThrowsError(try load(PathwayMap.self, c, two, "pathways/coding/plan", "PUT", request))
        c.change("posts", id: posted.id) { $0["status"] = "hidden" }
        let unavailable = try load(PathwayMap.self, c, two, "pathways").topics.first { $0.id == "coding" }?.plan
        XCTAssertEqual(unavailable?.storyState, "UNAVAILABLE")
        XCTAssertNil(unavailable?.storyTitle)
        XCTAssertNil(unavailable?.storyId)
    }

    func testGuideEditorChecksVersionsAndNotifiesOnlyCurrentWatches() throws {
        let c = TrialCampus(directory: nil)
        let one = try c.activate(1)
        let rules = "admin/pathways/competition/rules"
        let issues = "admin/pathways/corrections"
        let watched = try load(PathwayMap.self, c, one, "pathways").topics.first { $0.id == "competition" }
        let ruleID = try XCTUnwrap(watched?.rule?.id)
        XCTAssertThrowsError(try load([PathwayRule].self, c, one, rules))
        XCTAssertTrue(try load(Bool.self, c, one, "pathways/competition/corrections", "POST",
                               ["detail": "请核对原型图格式", "ruleId": ruleID, "expectedSchoolId": 1]))
        let admin = try c.activate(4)
        let pending = try XCTUnwrap(try load(PathwayCorrectionPage.self, c, admin, issues).items.first)
        XCTAssertTrue(try load(Bool.self, c, admin, issues + "/\(pending.id)/resolve", "POST", ["resolution": "已补充格式要求"]))
        XCTAssertTrue(try load(PathwayCorrectionPage.self, c, admin, issues).items.isEmpty)
        let demand = try load([PathwayDemand].self, c, admin, "admin/pathways/demand")
        XCTAssertTrue(demand.contains { $0.topic == "competition" && $0.minimum == 5 })
        let old = try XCTUnwrap(try load([PathwayRule].self, c, admin, rules).first)
        let form: TrialRow = ["scope": "SCHOOL", "eligibility": "CHECK", "priority": "HIGH", "version": old.version,
                              "sourceName": "体验通知", "sourceUrl": "https://example.org/notice", "excerpt": "请上传一张原型图",
                              "expiresAt": c.iso(86400)]
        let newer = try load(PathwayRule.self, c, admin, rules, "POST", form)
        XCTAssertNotEqual(newer.id, ruleID)
        XCTAssertThrowsError(try load(PathwayRule.self, c, admin, rules, "POST", form))
        let again = try c.activate(1)
        let read = "pathways/competition/watch/read"
        let before = try load(PathwayMap.self, c, again, read, "POST", ["ruleId": ruleID])
        XCTAssertEqual(before.topics.first(where: { $0.id == "competition" })?.watch?.unread, true)
        let after = try load(PathwayMap.self, c, again, read, "POST", ["ruleId": newer.id])
        XCTAssertEqual(after.topics.first(where: { $0.id == "competition" })?.watch?.unread, false)
    }

    func testActivityWalletCreditsOnlyTheRemainingDailyBudget() throws {
        let c = TrialCampus(directory: nil)
        let one = try c.activate(1)
        let before = try load(WalletView.self, c, one, "wallet/me")
        XCTAssertEqual(before.entries.reduce(0) { $0 + $1.amount }, before.balance)
        XCTAssertEqual(before.entries.first { $0.sourceId == 707 }?.amount, 3)
        XCTAssertEqual(c.trialActivityReward(1, event: 701, xp: 8, coins: 90, reason: "现场签到"), 90)
        XCTAssertEqual(c.trialActivityReward(1, event: 704, xp: 10, coins: 20, reason: "现场签到"), 10)
        let full = try load(WalletView.self, c, one, "wallet/me")
        XCTAssertEqual(full.balance, before.balance + 100)
        XCTAssertEqual(full.dailyCap, full.earnedToday)
        XCTAssertEqual(full.entries.first?.balanceAfter, full.balance)
        XCTAssertEqual(c.trialActivityReward(1, event: 704, xp: -10, coins: -10, reason: "撤销签到"), -10)
        XCTAssertEqual(try load(WalletView.self, c, one, "wallet/me").earnedToday, 90)
        let newcomer = try c.activate(99)
        XCTAssertEqual(try load(WalletView.self, c, newcomer, "wallet/me").balance, 0)
    }
}
