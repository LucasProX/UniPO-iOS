import Foundation
import XCTest
@testable import UniPOCore

final class GuideQuestionTests: XCTestCase {
    private func sample(_ includeWatch: Bool = true, id: String = "cet4", year: Int? = 1,
                        major: String? = nil, timing: String? = nil, entryYear: Int? = 2026,
                        ruleYear: Int? = nil, priority: String = "NORMAL", rulePriority: String? = nil,
                        peer: String? = nil) throws -> PathwayMap {
        var row: [String:Any] = [
            "id":"cet4","title":"大学英语四级","version":1,"groupName":"证书","value":"英语能力的一项依据",
            "priority":"NORMAL","reason":"先看学校要求","timing":"每轮报名时核实","startYear":1,"endYear":4,
            "audience":"核对学籍","tradeoff":"投入时间","reference":"通用","steps":["查通知"],
            "rule":["id":43,"scope":"MAJOR","eligibility":"ELIGIBLE","priority":"NORMAL","sourceName":"教务处",
                "sourceUrl":"https://example.org","excerpt":"本期对当前年级开放","expiresAt":"2026-12-10T10:00:00+08:00",
                "reviewedAt":"2026-09-01T10:00:00+08:00","version":2,"active":true,"deadlineAt":"2026-11-01T10:00:00+08:00"]
        ]
        row["id"] = id
        row["priority"] = priority
        if var rule = row["rule"] as? [String:Any] {
            rule["entryYear"] = ruleYear
            rule["priority"] = rulePriority ?? "NORMAL"
            row["rule"] = rule
        }
        if id != "cet4" && id != "cet6" && rulePriority == nil { row.removeValue(forKey: "rule") }
        if let timing { row["timing"] = timing }
        if includeWatch { row["watch"] = ["unread":true,"lastNoticeAt":"2026-09-03T10:30:00+08:00"] }
        var root:[String:Any] = ["school":"样本校","editor":false,"goal":"EXPLORE","topics":[row]]
        if let peer {
            var other = row
            other["id"] = "coding"
            other["priority"] = peer
            other["rule"] = nil
            root["topics"] = [other,row]
        }
        root["studyYear"] = year
        root["entryYear"] = entryYear
        root["major"] = major
        if includeWatch { root["watchAvailable"] = true }
        return try JSONDecoder().decode(PathwayMap.self, from: JSONSerialization.data(withJSONObject:root))
    }

    func testInternshipTimelineAndActionAreIndependent() throws {
        let timeline = "大一了解方向，大二尝试短项目，大三留意暑期岗位。"
        let profile = try sample(false, id: "internship", major: "经济学", timing: timeline)
        let topic = try XCTUnwrap(profile.topics.first)
        let q = GuideQuestion("计算机实习什么时候开始")
        XCTAssertEqual(q.answer(topic, profile: profile).1, timeline)
        let step = try XCTUnwrap(q.timingAction(topic, profile: profile))
        XCTAssertEqual(step.year, 1)
        XCTAssertTrue(step.text.contains("课表查询"))
        XCTAssertEqual(profile.major, "经济学")
        XCTAssertTrue(GuideQuestion("实习什么时候去").timingAction(topic, profile: profile)?.text.contains("真实任务") == true)
        let all = ["大一","大二","大三","大四"].compactMap {
            GuideQuestion($0 + "计算机实习什么时候开始").timingAction(topic, profile: profile)?.text
        }
        XCTAssertEqual(Set(all).count, 4)
        XCTAssertTrue(all.contains { $0.contains("技术实习") })
        XCTAssertEqual(profile.studyYear, 1)
        let technical = try sample(false, id: "internship", year: 3, major: "软件工程")
        XCTAssertTrue(GuideQuestion("实习几月开始").timingAction(topic, profile: technical)?.text.contains("技术实习") == true)
    }

    func testTimelineDoesNotAssumeYearOrMixTopics() throws {
        let profile = try sample(false, id: "internship", year: nil)
        let topic = try XCTUnwrap(profile.topics.first)
        for text in ["实习什么时候去", "大一大二实习什么时候去", "大一实习申请时间", "大一实习和考研什么时候开始", "大三实习有什么用"] {
            XCTAssertNil(GuideQuestion(text).timingAction(topic, profile: profile), text)
        }
        let q = GuideQuestion("大二实习什么时候去")
        let action = try XCTUnwrap(q.timingAction(topic, profile: profile))
        XCTAssertEqual(action.year, 2)
        let same = try sample(false, id: "internship", year: 2, timing: action.text + " ")
        XCTAssertNil(q.timingAction(same.topics[0], profile: same))
        let exam = try sample()
        XCTAssertNil(GuideQuestion("大一四级什么时候开始").timingAction(exam.topics[0], profile: exam))
    }

    func testGraduateTimelineDoesNotReplaceEnrollmentEvidence() throws {
        let profile = try sample(false, id: "grad", year: 3, timing: "对照目标院校要求安排复习。")
        let topic = try XCTUnwrap(profile.topics.first)
        let prep = GuideQuestion("考研什么时候开始复习")
        XCTAssertTrue(prep.timingAction(topic, profile: profile)?.text.contains("限时诊断") == true)
        XCTAssertEqual(prep.answer(topic, profile: profile).1, topic.timing)
        let apply = GuideQuestion("考研什么时候报名")
        XCTAssertNil(apply.timingAction(topic, profile: profile))
        XCTAssertTrue(apply.answer(topic, profile: profile).1.contains("研招公告"))
        XCTAssertEqual(GuideQuestion("考研怎么报名").answer(topic, profile: profile).0, "本期招生条件待核实")
    }
    func testTwoNativeClientsUseTheSameIntents() {
        let cases = [
            ("大一计算机专业能否报四级","cet4","eligibility"),
            ("考研究生从几月复习","grad","timing"),
            ("计算机实习什么时候去","internship","timing"),
            ("就业的时候，教资有什么用？","teacher","purpose"),
            ("普通话证书是干嘛用的","mandarin","purpose"),
            ("怎么准备第一份简历","resume","steps"),
            ("大三考公大概提前多久","public","timing"),
            ("大学英语ＣＥＴ－６ 到底重要吗","cet6","purpose")
        ]
        for (text, id, hint) in cases {
            let value = GuideQuestion(text)
            XCTAssertEqual(value.topics, [id],text)
            XCTAssertEqual(value.intent, hint,text)
        }
        XCTAssertTrue(GuideQuestion.examples.allSatisfy { GuideQuestion($0).hasAnswer })
        XCTAssertEqual(GuideQuestion("普通话和英语四级先考哪个").topics, ["mandarin","cet4"])
        XCTAssertEqual(GuideQuestion("四、六级有必要吗").topics, ["cet4","cet6"])
    }

    func testRouteAndExamDisambiguation() {
        XCTAssertEqual(GuideQuestion("大一该干什么").route, "explore")
        XCTAssertEqual(GuideQuestion("计算机专业大一该学什么").route, "software")
        XCTAssertEqual(GuideQuestion("大三视觉传达方向该做什么").year, 3)
        XCTAssertEqual(GuideQuestion("考计算机四级").topics, ["ncre"])
        XCTAssertEqual(GuideQuestion("免试研究生").topics, ["recommend"])
        XCTAssertTrue(GuideQuestion("日语四级").topics.isEmpty)
        XCTAssertFalse(GuideQuestion("计算机出二手书").hasAnswer)
    }

    func testProgramNamesAvoidAnUnintendedTeachingRoute() throws {
        XCTAssertEqual(GuideQuestion("26级软件专业学什么").route,"software")
        XCTAssertEqual(GuideQuestion("大一工程管理专业学什么").route,"engineering")
        XCTAssertEqual(GuideQuestion("英语（非 师范）大一该学什么").route,"exchange")
        XCTAssertEqual(GuideQuestion("英语师范大一学什么").route,"teaching")
        XCTAssertNotEqual(GuideQuestion("非师范专业学什么").route,"teaching")
        XCTAssertEqual(GuideQuestion("非师范学生想当老师要准备什么").topics,["teacher"])
        let computing = try sample(false,id:"internship",year:3,major:"数据 科学")
        let question = GuideQuestion("实习什么时候开始")
        XCTAssertTrue(question.timingAction(computing.topics[0],profile:computing)?.text.contains("技术实习") == true)
    }

    func testDeadlineResetsOrderBadgeAndRecommendationAtTheSameInstant() throws {
        let limit = try XCTUnwrap(BulletinDraft.parse("2026-11-01T10:00:00+08:00"))
        let open = limit.addingTimeInterval(-1)
        let profile = try sample(id:"mandarin",priority:"LOW",rulePriority:"HIGH",peer:"NORMAL")
        let topic = profile.topics[1]
        XCTAssertEqual(profile.topics(for:1,now:open).map(\.id),["mandarin","coding"])
        XCTAssertEqual(profile.topics(for:1,now:limit).map(\.id),["coding","mandarin"])
        XCTAssertEqual(profile.topics(for:2,now:open).map(\.id),["coding","mandarin"])
        XCTAssertEqual(topic.priorityTitle(at:open),"优先了解")
        XCTAssertEqual(topic.priorityTitle(at:limit),"按需了解")
        XCTAssertEqual(topic.rank(at:open),1)
        XCTAssertEqual(topic.rank(at:limit),2)
        XCTAssertEqual(topic.priorityScore(open),6)
        XCTAssertEqual(topic.priorityScore(limit),1)
        XCTAssertEqual(topic.rule?.eligibilityTitle(at:limit),"本期办理已截止，等待新通知")
        XCTAssertEqual(StudyDecision(profile.topics[0],topic,now:open).heading,"先核对普通话的截止时间")
        XCTAssertEqual(StudyDecision(profile.topics[0],topic,now:limit).heading,"先核对哪一项有硬性要求")
        let second = try sample(id:"mandarin",priority:"HIGH",rulePriority:"HIGH",peer:"LOW")
        let expired = second.topics[1]
        let result = StudyDecision(second.topics[0],expired,now:limit)
        XCTAssertEqual(result.detail,expired.value)
        XCTAssertNotEqual(result.detail,expired.reason)
        let question = GuideQuestion("普通话？")
        XCTAssertEqual(question.answer(expired,profile:second,now:open).1,expired.reason)
        XCTAssertEqual(question.answer(expired,profile:second,now:limit).1,expired.value)
    }

    func testUnreadVersionAndEligibilityExpireTogether() throws {
        let profile = try sample()
        let topic = try XCTUnwrap(profile.topics.first)
        let good = try XCTUnwrap(BulletinDraft.parse("2026-10-28T10:00:00+08:00"))
        let bad = try XCTUnwrap(BulletinDraft.parse("2026-11-01T10:00:00+08:00"))
        XCTAssertTrue(profile.watchAvailable == true)
        XCTAssertEqual(profile.watched(at:good).map(\.id), ["cet4"])
        XCTAssertTrue(topic.hasUpdate(at:good))
        XCTAssertFalse(topic.hasUpdate(at:bad))
        let q = GuideQuestion("大一能不能考四级")
        XCTAssertEqual(q.answer(topic,profile:profile,now:good).0, "本期资料显示符合条件")
        XCTAssertEqual(q.answer(topic,profile:profile,now:bad).0, "旧规定已过期")
        XCTAssertEqual(GuideQuestion("大二可以考四级吗").answer(topic,profile:profile,now:good).0, "请核对提问的年级")
    }

    func testCohortsNeverCreateEnglishSubjectsOrReorderTheComparison() {
        for prefix in ["2026级","2024级","26级","24级","２０２６ 级","2026年入学","26入学"] {
            let plan = GuideQuestion(prefix + "计算机专业该学什么")
            XCTAssertEqual(plan.route,"software",prefix)
            XCTAssertTrue(plan.topics.isEmpty,prefix)
            XCTAssertEqual(GuideQuestion(prefix + "可以考四级吗").topics,["cet4"],prefix)
            XCTAssertEqual(GuideQuestion(prefix + "可以考六级吗").topics,["cet6"],prefix)
        }
        XCTAssertEqual(GuideQuestion("46级有用吗").topics,["cet4","cet6"])
        XCTAssertEqual(GuideQuestion("26级可以报4、6级吗").topics,["cet4","cet6"])
        XCTAssertEqual(GuideQuestion("计算机4级能不能考").topics,["ncre"])
        XCTAssertEqual(GuideQuestion("大一计算机４级和英语四级哪个有用").topics,["ncre","cet4"])
        XCTAssertEqual(GuideQuestion("普通话、日语四级和英语六级有什么区别").topics,["mandarin","cet6"])
        XCTAssertEqual(GuideQuestion("免试研究生和考研怎么选").topics,["recommend","grad"])
        XCTAssertEqual(GuideQuestion("英语六级和计算机四级谁更重要").topics,["cet6","ncre"])
    }

    func testMultiGradeAndGraduationQuestionsHideSourceDeadlineAndPersonalPreference() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-10-28T10:00:00+08:00"))
        let map = try sample()
        let topic = try XCTUnwrap(map.topics.first)
        let groups = [
            ("大一大二","请分年级核对"), ("大二和大一","请分年级核对"), ("2024级与2026级","请分年级核对"),
            ("2026届","请核对入学年份"), ("26届","请核对入学年份"), ("2024级","请核对入学年份"),
            ("24年入学","请核对入学年份"), ("2026级大二","请核对提问的年级")
        ]
        for (prefix,title) in groups {
            for query in ["可以考四级吗","英语四级什么时候报名","可以考四六级吗"] {
                let question = GuideQuestion(prefix + query)
                let answer = question.answer(topic,profile:map,now:now)
                XCTAssertEqual(answer.0,title,prefix + query)
                XCTAssertFalse(answer.1.contains("本期对当前年级开放"))
                XCTAssertNil(question.source(topic,profile:map,now:now))
                if query.contains("四六级") {
                    let other = try XCTUnwrap(sample(id:"cet6").topics.first)
                    XCTAssertTrue(question.compare)
                    XCTAssertEqual(question.answer(other,profile:map,now:now).0,title)
                    XCTAssertNil(question.source(other,profile:map,now:now))
                }
            }
            let preference = GuideQuestion(prefix + "英语四级和普通话先考哪个")
            XCTAssertEqual(preference.answer(topic,profile:map,now:now).1,topic.value)
        }
        for prefix in ["2026级","26级","26级与2026级","大一","2026年入学的大一"] {
            let query = GuideQuestion(prefix + "四级报名什么时候截止")
            XCTAssertNil(query.yearNotice(map),prefix)
            XCTAssertEqual(query.source(topic,profile:map,now:now)?.sourceName,"教务处")
            XCTAssertTrue(query.answer(topic,profile:map,now:now).0.contains("2026年11月1日"))
        }
    }

    func testMissingProfileAndRuleForAnotherEntryYearCannotAuthorizeTheQuestion() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-10-28T10:00:00+08:00"))
        for map in [try sample(entryYear:nil), try sample(year:nil), try sample(year:5), try sample(entryYear:0)] {
            let topic = try XCTUnwrap(map.topics.first)
            for text in ["大一可以报四级吗","26级可以报四级吗"] {
                let query = GuideQuestion(text)
                XCTAssertNotNil(query.yearNotice(map))
                XCTAssertNil(query.source(topic,profile:map,now:now))
                XCTAssertFalse(query.answer(topic,profile:map,now:now).1.contains("本期对当前年级开放"))
            }
        }
        let wrong = try sample(ruleYear:2025)
        let topic = try XCTUnwrap(wrong.topics.first)
        let prompt = GuideQuestion("2026级可以报四级吗")
        XCTAssertNil(prompt.source(topic,profile:wrong,now:now))
        XCTAssertEqual(prompt.yearNotice(wrong)?.0,"请核对入学年份")
        XCTAssertEqual(prompt.answer(topic,profile:wrong,now:now).0,"请核对入学年份")
    }

    func testOnlyAnExplicitSingleGradeCanOfferGeneralActionOutsideProfile() throws {
        let map = try sample(id:"internship",major:"软件工程")
        let topic = try XCTUnwrap(map.topics.first)
        for text in ["大二大一实习什么时候开始","2026届实习什么时候开始","24级实习什么时候开始","2024级与26级实习什么时候开始"] {
            let query = GuideQuestion(text)
            XCTAssertEqual(query.year,0)
            XCTAssertNil(query.timingAction(topic,profile:map))
        }
        let general = try XCTUnwrap(GuideQuestion("大三实习什么时候开始").timingAction(topic,profile:map))
        XCTAssertEqual(general.year,3)
        XCTAssertFalse(general.text.contains("技术实习"))
        let computing = try XCTUnwrap(GuideQuestion("大三计算机实习什么时候开始").timingAction(topic,profile:map))
        XCTAssertTrue(computing.text.contains("技术实习"))
        XCTAssertEqual(GuideQuestion("大一大二计算机专业学什么").year,0)
    }

    func testCompatibilityBeforeWatchSupportAndPrivateCounts() throws {
        let profile = try sample(false)
        XCTAssertNil(profile.watchAvailable)
        XCTAssertTrue(profile.watched().isEmpty)
        let groups = try JSONDecoder().decode([PathwayDemand].self, from:
            Data(#"[{"topic":"cet4","scope":"MAJOR","minimum":10}]"#.utf8))
        XCTAssertEqual(groups.first?.minimum, 10)
        XCTAssertEqual(groups.first?.scopeTitle, "本专业")
    }
}
