import XCTest
@testable import UniPOCore

final class SchoolBulletinTests: XCTestCase {
    func testCorrectionStaysWithTheEditionUntilTheWriterConfirms() throws {
        let original = try sample()
        let revision = try sample(properties: ["version":3])
        let other = try sample(properties: ["id":"b","version":3])
        let withdrawn = try sample(properties: ["version":4, "state":"WITHDRAWN", "reported":true])
        var draft = BulletinFeedbackDraft()
        draft.write("  \n", on:original, owner:"one")
        XCTAssertNil(draft.version)
        draft.write("材料不是两份", on:original, owner:"one")
        XCTAssertTrue(draft.canSubmit(original, owner:"one"))
        draft.write("材料应为一份", on:revision, owner:"one")
        XCTAssertEqual(draft.version,2)
        XCTAssertFalse(draft.canSubmit(revision, owner:"one"))
        draft.confirmEdition(other, owner:"one")
        draft.confirmEdition(revision, owner:"two")
        draft.confirmEdition(withdrawn, owner:"one")
        draft.write("覆盖", on:other, owner:"one")
        draft.write("覆盖", on:revision, owner:"two")
        XCTAssertEqual(draft.version,2)
        XCTAssertEqual(draft.message,"材料应为一份")
        draft.confirmEdition(revision, owner:"one")
        XCTAssertTrue(draft.canSubmit(revision, owner:"one"))
        draft.confirmEdition(original, owner:"one")
        XCTAssertEqual(draft.version,3)
        XCTAssertFalse(draft.canSubmit(withdrawn, owner:"one"))
        XCTAssertFalse(draft.received(withdrawn, owner:"one"))
        draft.write("", on:revision, owner:"one")
        XCTAssertFalse(draft.canSubmit(revision, owner:"one"))
        XCTAssertFalse(draft.belongs(to:revision.id, owner:"one"))
    }

    func testCorrectionLengthAndReceiptAreBoundToTheSameWriterAndNotice() throws {
        let initial = try sample()
        let acknowledged = try sample(properties:["reported":true])
        let first = String(repeating:"🎓",count:200)
        var draft = BulletinFeedbackDraft()
        draft.write(first + "好", on:initial, owner:"one")
        XCTAssertFalse(draft.canSubmit(initial, owner:"one"))
        draft.write(first, on:initial, owner:"one")
        XCTAssertTrue(draft.canSubmit(initial, owner:"one"))
        XCTAssertFalse(draft.received(initial, owner:"one"))
        XCTAssertFalse(draft.received(acknowledged, owner:"two"))
        for extra in [["version":3], ["id":"b"], ["state":"WITHDRAWN"]] as [[String:Any]] {
            let other = try sample(properties:extra.merging(["reported":true]) { lhs, _ in lhs })
            XCTAssertFalse(draft.received(other, owner:"one"))
        }
        XCTAssertTrue(draft.received(acknowledged, owner:"one"))
        draft.write("", on:initial, owner:"one")
        XCTAssertFalse(draft.received(acknowledged, owner:"one"))
    }

    func testRevisionAndWithdrawalIncludeTheOriginalSchoolAndConfirmedEdition() throws {
        let source = try sample()
        var draft = BulletinDraft(source,schoolId:41)
        XCTAssertNoThrow(try draft.verify(school:41,original:source))
        XCTAssertThrowsError(try draft.verify(school:41,original:nil))
        XCTAssertThrowsError(try draft.verify(school:42,original:source))
        XCTAssertThrowsError(try BulletinDraft(schoolId:41).verify(school:41,original:source))
        XCTAssertEqual(PublicationCopy.bulletin(draft,school:"甲").slot,.revision(source.id,source.version))
        for state in ["ACTIVE","REVIEW","WITHDRAWN"] {
            draft.state = state
            XCTAssertEqual(draft.body["version"] as? Int,source.version)
            XCTAssertEqual(draft.body["expectedSchoolId"] as? Int64,41)
            XCTAssertEqual(draft.body["state"] as? String,state)
        }
    }

    func testAlternateTimeFormatsAndShanghaiDate() throws {
        let midnight = try XCTUnwrap(BulletinDraft.parse("2026-09-01T00:00:00+08:00"))
        let sameTime = try XCTUnwrap(BulletinDraft.parse("2026-08-31T16:00:00.000Z"))
        XCTAssertEqual(midnight, sameTime)
        XCTAssertEqual(BulletinDraft.compactDeadline(sameTime).time,"00:00")
        XCTAssertTrue(BulletinDraft.compactDeadline(sameTime).day.hasPrefix("9月1日"))
        var draft = BulletinDraft()
        draft.publishedOn = sameTime
        XCTAssertEqual(draft.body["publishedOn"] as? String, "2026-09-01")
        XCTAssertFalse(draft.ready)
        XCTAssertEqual(draft.version, 0)
    }

    func testSearchCoversAliasAndMultipleFields() throws {
        let item = try sample()
        XCTAssertTrue(item.matches("CET-4　新生  教务"))
        XCTAssertFalse(item.matches("CET-6 新生"))
        XCTAssertFalse(item.matches("四级 已毕业"))
        XCTAssertFalse(item.matches("%"))
    }

    func testBulletinWindowRejectsStaleOrRepeatedPositionsAndRoleChanges() throws {
        let item = try sample()
        func page(_ next:String?, canEdit:Bool = false) -> BulletinPage {
            BulletinPage(canEdit:canEdit,authority:false,items:[item],nextCursor:next)
        }
        var window = BulletinWindow()
        try window.append(page("first"),after:nil)
        try window.append(page("second"),after:"first")
        XCTAssertEqual(window.pages,2)
        XCTAssertEqual(window.items.count,1)
        XCTAssertThrowsError(try window.append(page("third"),after:"first"))
        XCTAssertThrowsError(try window.append(page("first"),after:"second"))
        XCTAssertThrowsError(try window.append(page("third",canEdit:true),after:"second"))
        XCTAssertEqual(window.pages,2)
        try window.append(page(nil),after:"second")
        XCTAssertNil(window.nextCursor)
        XCTAssertThrowsError(try window.append(page(nil),after:nil))
    }

    func testOfficialLabelNotInferredFromSchool() throws {
        let data = Data(#"""
        {"id":"a","version":1,"origin":"EDITOR","state":"REVIEW","title":"选课",
         "audience":"新生","instructions":"查看原文","evidence":"系统回执","sourceName":"教务",
         "sourceUrl":"https://example.org/test","publishedOn":"2026-09-01","deadline":"2026-09-05T10:00:00+08:00",
         "changeNote":"暂停","recordedAt":"2026-09-02T11:00:00+08:00","following":true,"reported":false,"feedbackCount":0}
        """#.utf8)
        let row = try JSONDecoder().decode(SchoolBulletin.self, from: data)
        XCTAssertEqual(row.sourceLabel, "编辑整理")
        XCTAssertEqual(row.statusLabel, "等待复核")
        let next = BulletinDraft(row)
        XCTAssertEqual(next.state, "REVIEW")
        XCTAssertEqual(next.version, 1)
        XCTAssertTrue(next.changeNote.isEmpty)
    }

    private func sample(_ previous: Int? = nil, revision: Int? = 1,
                        deadline: String = "2026-09-05T17:00:00+08:00", properties:[String:Any] = [:]) throws -> SchoolBulletin {
        var json: [String:Any] = [
            "id":"a", "version":2, "origin":"EDITOR", "state":"ACTIVE", "title":"四级",
            "audience":"新生", "instructions":"查看原文", "evidence":"系统回执", "sourceName":"教务",
            "sourceUrl":"https://example.org/test", "publishedOn":"2026-09-01", "deadline":deadline,
            "changeNote":"更正", "recordedAt":"2026-09-02T11:00:00+08:00", "following":true, "reported":false,
            "feedbackCount":0
        ]
        json.merge(properties) { _,new in new }
        json["completedVersion"] = previous
        json["progressRevision"] = revision
        return try JSONDecoder().decode(SchoolBulletin.self, from: JSONSerialization.data(withJSONObject:json))
    }

    func testNoDeadlineReviewTimeDoesNotBecomeATaskOrOfficialSeal() throws {
        let info = try sample(properties:["state":"INFO","importance":"HIGH","publisherKind":"STUDENT",
                                          "publisherName":"校学生会","sourceName":"教务处"])
        let until = try XCTUnwrap(BulletinDraft.parse(info.deadline))
        let before = until.addingTimeInterval(-30)
        XCTAssertEqual(info.status(at:until),"REVIEW")
        XCTAssertEqual(info.timeLabel(at:before),"无办理期限")
        XCTAssertEqual(info.sourceLabel,"学生组织 · 校学生会")
        XCTAssertTrue(info.matches("学生会"))
        XCTAssertFalse(info.official)
        XCTAssertEqual(info.rank(at:before),1)
        XCTAssertFalse(BulletinShelf.due.contains(info,at:before))
        XCTAssertTrue(BulletinShelf.following.contains(info,at:before))
        XCTAssertNil(CampusAppointment.deadline(info,at:before))
        XCTAssertThrowsError(try info.recordBody(true,now:before))
        var draft = BulletinDraft(info)
        draft.publisherGrantId = 48
        XCTAssertEqual(draft.state,"INFO")
        XCTAssertEqual(draft.body["importance"] as? String,"HIGH")
        XCTAssertEqual(draft.body["publisherGrantId"] as? Int64,48)
        XCTAssertNil(draft.body["publisherName"])
        XCTAssertEqual(BulletinDraft().state,"ACTIVE")
        let needsCheck = try sample(properties:["state":"REVIEW","informational":true])
        XCTAssertEqual(needsCheck.status(at:before),"REVIEW")
        XCTAssertEqual(BulletinDraft(needsCheck).state,"INFO")
        XCTAssertEqual(try BulletinDraft(sample(properties:["state":"EXPIRED"])).state,"REVIEW")
    }

    func testRankingAndRemainingDaysFollowCampusMidnight() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-09-05T15:59:00Z"))
        let soon = try sample(deadline:"2026-09-05T16:01:00Z")
        XCTAssertEqual(soon.timeLabel(at:now),"明天截止")
        XCTAssertEqual(soon.timeLabel(at:now.addingTimeInterval(60)),"今天截止")
        XCTAssertEqual(soon.rank(at:now),0)
        let later = try sample(deadline:"2026-10-05T00:01:00+08:00")
        XCTAssertEqual(later.timeLabel(at:now),"还有 30 天")
        XCTAssertEqual(later.rank(at:now),2)
        XCTAssertEqual(try sample(2,deadline:soon.deadline).rank(at:now),4)
        XCTAssertEqual(try sample(1,deadline:later.deadline).rank(at:now),1)
    }

    func testHighPriorityTreatmentEndsWithTheCurrentEditionOrDeadline() throws {
        let item = try sample(properties:["importance":"HIGH"])
        let end = try XCTUnwrap(BulletinDraft.parse(item.deadline))
        let before = end.addingTimeInterval(-10)
        XCTAssertTrue(item.emphasizePriority(at:before))
        XCTAssertFalse(item.emphasizePriority(at:end))
        XCTAssertFalse(try sample(2,properties:["importance":"HIGH"]).emphasizePriority(at:before))
        XCTAssertTrue(try sample(1,properties:["importance":"HIGH"]).emphasizePriority(at:before))
        XCTAssertFalse(try sample(properties:["importance":"HIGH","state":"WITHDRAWN"]).emphasizePriority(at:before))
        XCTAssertFalse(try sample(properties:["importance":"HIGH","state":"REVIEW"]).emphasizePriority(at:before))
        XCTAssertFalse(try sample().emphasizePriority(at:before), "An imminent due date alone is not a publisher's priority flag")
    }

    func testPriorityWindowPromotesImminentDeadlinesWithoutReorderingSearchResults() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-09-05T08:30:00Z"))
        let first = try sample(properties:["id":"a"])
        let second = try sample(properties:["id":"b"])
        let later = try sample(deadline:"2026-09-06T13:00:00+08:00",properties:["id":"later"])
        let checked = try sample(2,properties:["id":"done"])
        let attention = try sample(1,deadline:"2026-09-15T13:00:00+08:00",properties:["id":"change"])
        let items = [checked,attention,later,second,first]
        let board = BulletinShelf.all
        XCTAssertEqual(board.readingOrder(items,at:now,searching:false).map { $0.item.id },["a","b","later","change","done"])
        XCTAssertEqual(board.readingOrder(items,at:now,searching:true).map { $0.item.id },items.map { $0.id })
        let advanced = board.readingOrder(items,at:now.addingTimeInterval(1801),searching:false)
        XCTAssertEqual(advanced.map { $0.rank },[0,1,5,5,5])
    }

    func testDeadlineAndConfirmationAreBoundToEditionAndInstant() throws {
        let at = try XCTUnwrap(BulletinDraft.parse("2026-09-05T09:00:00Z"))
        XCTAssertEqual(BulletinDraft.campusStamp(at),"2026年9月5日 17:00")
        let before = at.addingTimeInterval(-1)
        let changed = try sample(1)
        let complete = try sample(2)
        XCTAssertTrue(changed.needsReview)
        XCTAssertTrue(complete.checkedEdition)
        XCTAssertFalse(changed.checkedEdition)
        XCTAssertTrue(BulletinShelf.recorded.contains(changed,at:before))
        XCTAssertFalse(BulletinShelf.due.contains(complete,at:before))
        XCTAssertTrue(BulletinShelf.due.contains(changed,at:before))
        XCTAssertFalse(BulletinShelf.due.contains(changed,at:at))
        XCTAssertEqual(try sample(deadline:"bad").status(at:before),"REVIEW")
        XCTAssertEqual(changed.status(at:at),"EXPIRED")
        XCTAssertThrowsError(try changed.recordBody(true,now:at))
        XCTAssertThrowsError(try sample(revision:nil).recordBody(true,now:before))
        let body = try changed.recordBody(true,now:before)
        XCTAssertEqual(Set(body.keys),["version","revision","completed"])
        XCTAssertEqual(body["version"] as? Int,2)
        XCTAssertEqual(body["revision"] as? Int,1)
        XCTAssertEqual(try complete.recordBody(false,now:at)["completed"] as? Bool,false)
    }

    func testDeadlineDoesNotOccupyTimeAndCompletionKeepsDayRecord() throws {
        let when = try XCTUnwrap(BulletinDraft.parse("2026-09-05T17:00:00+08:00"))
        let now = when.addingTimeInterval(-90)
        var agenda = CampusAgenda()
        let done = try XCTUnwrap(CampusAppointment.deadline(try sample(2),at:now))
        agenda.receive(.bulletin,items:[done])
        XCTAssertTrue(agenda.shown(on:nil,now:now).isEmpty)
        XCTAssertEqual(agenda.shown(on:when,now:now),[done])
        let changed = try XCTUnwrap(CampusAppointment.deadline(try sample(1),at:now))
        agenda.receive(.bulletin,items:[changed])
        XCTAssertEqual(agenda.shown(on:nil,now:now),[changed])
        XCTAssertTrue(agenda.conflicts(at:now,minutes:60).isEmpty)
        XCTAssertTrue(agenda.shown(on:nil,now:when).isEmpty)
        XCTAssertNil(CampusAppointment.deadline(try sample(1),at:when))
    }

    func testSameDeadlineRequiresSameEditionAndPersonalRevisionForLocalReminder() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-09-05T08:00:00Z"))
        let displayed = try XCTUnwrap(CampusAppointment.deadline(try sample(),at:now)?.reminder)
        let changed = try XCTUnwrap(CampusAppointment.deadline(try sample(properties:["version":3]),at:now)?.reminder)
        let undone = try XCTUnwrap(CampusAppointment.deadline(try sample(revision:3),at:now)?.reminder)
        XCTAssertEqual(displayed.date,changed.date)
        XCTAssertEqual(displayed.link,undone.link)
        XCTAssertNotEqual(displayed,changed)
        XCTAssertNotEqual(displayed,undone)
        XCTAssertNil(CampusAppointment.deadline(try sample(2),at:now)?.reminder)
        XCTAssertNil(CampusAppointment.deadline(try sample(properties:["following":false]),at:now)?.reminder)
    }

    func testOnlyPublicHTTPSWithoutCredentialsMayBeShownAsOriginal() throws {
        XCTAssertEqual(try sample().source?.host,"example.org")
        for source in ["http://example.org","https://user@example.org","https://campus.example.invalid/","file:///doc","https:///doc"] {
            XCTAssertNil(BulletinDraft.source(source))
        }
    }

    func testOnlyVerifiedApplicableOpenDeadlinesAreSorted() throws {
        func topic(_ name: String, _ day: String, _ eligibility: String = "ELIGIBLE", active: Bool = true,
                   id: Int64 = 5, plan: String = "NONE") -> PathwayTopic {
            let rule = PathwayRule(id: id, scope: "SCHOOL", eligibility: eligibility, priority: "HIGH",
                                   sourceName: "校历", sourceUrl: "https://example.org", excerpt: "资料",
                                   expiresAt: "2026-12-10T10:00:00+08:00", reviewedAt: "2026-09-01T10:00:00+08:00",
                                   entryYear: nil, version: 1, deadlineAt: "2026-09-\(day)T10:00:00+08:00", active: active)
            return PathwayTopic(id: name, title: name, groupName: "证书", value: "", audience: "", timing: "",
                                tradeoff: "", reference: "", priority: "HIGH", reason: "", steps: [], startYear: 1,
                                endYear: 4, version: 1, sourceUrl: nil, rule: rule,
                                plan: PathwayPlan(version: 1, favorite: false, sourceChanged: false, state: plan,
                                                  stepNote: nil, remindAt: nil, remindedAt: nil, completedAt: nil,
                                                  storyId: nil, storyState: nil, storyTitle: nil))
        }
        let map = PathwayMap(school: "样本校", college: nil, major: nil, entryYear: 2026, studyYear: 1,
                             goal: "EXPLORE", editor: false, majorEditor: false,
                             topics: [topic("later","12"), topic("unknown","07","CHECK"),
                                      topic("closed","05"), topic("stale","10",active: false), topic("first","08"),
                                      topic("skipped","06",plan: "SKIPPED"), topic("done","06",plan: "DONE"),
                                      topic("void","06",id: 0), topic("ineligible","06","INELIGIBLE"),
                                      topic("same","08",plan: "PLANNED")])
        let now = try XCTUnwrap(BulletinDraft.parse("2026-09-05T10:00:00+08:00"))
        XCTAssertEqual(map.applicableDeadlines(now: now).map(\.id), ["first","same","later"])
        let closes = try XCTUnwrap(BulletinDraft.parse("2026-09-08T02:00:00Z"))
        XCTAssertEqual(map.applicableDeadlines(now: closes).map(\.id), ["later"])
        XCTAssertEqual(BulletinDraft.campusStamp(closes), "2026年9月8日 10:00")
    }

    func testAttendanceWindowIsHalfOpen() throws {
        let item = GrowthParticipation(activityId: 91, title: "摄影", category: "CULTURE", location: "礼堂",
                                       organizerName: nil, startsAt: "2026-09-05T10:00:00+08:00",
                                       endsAt: "2026-09-05T11:00:00+08:00", activityStatus: "PUBLISHED",
                                       registrationStatus: "REGISTERED", checkedIn: false, checkedInAt: nil,
                                       checkinRevoked: false, xpGranted: 0, coinsGranted: 0)
        let start = try XCTUnwrap(BulletinDraft.parse(item.startsAt))
        XCTAssertFalse(item.canCheckIn(now: start.addingTimeInterval(-1801)))
        XCTAssertTrue(item.canCheckIn(now: start.addingTimeInterval(-1800)))
        XCTAssertFalse(item.canCheckIn(now: start.addingTimeInterval(3600)))
    }
}
