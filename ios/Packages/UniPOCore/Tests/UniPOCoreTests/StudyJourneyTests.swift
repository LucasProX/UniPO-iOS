import Foundation
import XCTest
@testable import UniPOCore

final class StudyJourneyTests: XCTestCase {
    private func resource<T: Decodable>(_ name: String) throws -> T {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<10 {
            url.deleteLastPathComponent()
            let source = url.appendingPathComponent("ios/UniPO/Resources/\(name).json")
            if FileManager.default.fileExists(atPath: source.path) {
                return try JSONDecoder().decode(T.self, from: Data(contentsOf: source))
            }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    func testNativeBookHasEveryExerciseAndNoImpliedEligibility() throws {
        let catalog: StudyCatalog = try resource("StudyTracks")
        let profile: PathwayMap = try resource("StudyGuides")
        XCTAssertEqual(catalog.tracks.count, 11)
        XCTAssertEqual(Set(catalog.tracks.flatMap(\.steps).map(\.id)).count, 88)
        XCTAssertEqual(profile.topics.count, 24)
        XCTAssertEqual(Set(profile.topics.map(\.id)),Set(catalog.choices.map(\.id)))
        XCTAssertTrue(profile.topics.allSatisfy { $0.rule == nil && $0.plan == nil && $0.title.count > 2 })
        for track in catalog.tracks {
            XCTAssertEqual(track.steps.map(\.term), Array(0..<8))
            for step in track.steps {
                XCTAssertEqual(step.trackID, track.id)
                XCTAssertTrue(profile.topics.contains { $0.id == step.guide })
                XCTAssertFalse(step.proof.isEmpty)
            }
        }
        let a = try XCTUnwrap(profile.topics.first { $0.id == "cet4" })
        let b = try XCTUnwrap(profile.topics.first { $0.id == "coding" })
        XCTAssertEqual(StudyDecision(b, a).heading, "先核实英语四级报考资格")
        XCTAssertEqual(b.guideName, "编程入门")
        XCTAssertEqual(catalog.ordered(major: "计算机科学", goals: ["WORK"], focus: nil).first?.id, "software")
        XCTAssertEqual(catalog.ordered(major: "计算机科学", goals: ["WORK"], focus: "design").first?.id, "design")
    }

    func testProgramSpecificityAndStudentChoiceBreakAmbiguousRouteMatches() throws {
        let catalog: StudyCatalog = try resource("StudyTracks")
        func first(_ major: String, goal: String = "EXPLORE", focus: String? = nil) -> String? {
            catalog.ordered(major: major, goals: [goal], focus: focus).first?.id
        }
        XCTAssertEqual(first("英语（非 师范）"), "exchange")
        XCTAssertEqual(first("英语（师范）"), "teaching")
        XCTAssertEqual(first("英语（非师范）", goal: "TEACH"), "teaching")
        XCTAssertEqual(first("英语（非师范）", goal: "TEACH", focus: "writing"), "writing")
        XCTAssertEqual(first("工程 管理"), "engineering")
        XCTAssertEqual(first("工程管理", goal: "WORK"), "engineering")
        XCTAssertEqual(first("行政管理"), "public")
        XCTAssertEqual(first("人工智能"), "software")
    }

    func testGuideLinksUseShortPublicNoticeSubjects() throws {
        let profile: PathwayMap = try resource("StudyGuides")
        let terms = Dictionary(uniqueKeysWithValues: profile.topics.map { ($0.id, $0.bulletinQuery) })
        for (slug, term) in ["cet4":"四级", "cet6":"六级", "teacher":"教师资格", "ncre":"计算机等级",
                             "recommend":"推免", "mandarin":"普通话", "internship":"实习"] {
            XCTAssertEqual(terms[slug], term)
        }
        XCTAssertTrue(terms.values.allSatisfy { !$0.isEmpty && $0.utf16.count <= 60 })
    }

    func testPracticePushOnlyPermitsAReadOnlyExerciseTarget() throws {
        let text = #"{"id":8,"category":"SYSTEM","type":"PRACTICE","title":"练习","body":"复习","read":false,"target":"unipo://practice/software-1"}"#
        let notice = try JSONDecoder().decode(AppNotification.self, from: Data(text.utf8))
        XCTAssertEqual(notice.destination, .practice("software-1"))
        for tail in ["software-0","software-9","x/1","software-1?done=true","software-2/edit","software-2/","X-2"] {
            let url = try XCTUnwrap(URL(string:"unipo://practice/" + tail))
            XCTAssertNil(CampusLink(url: url))
        }
    }

    func testProposalsAvoidClassesTravelTimeAndNonPreferredDates() throws {
        let day = try XCTUnwrap(StudyClock.date("2026-12-28"))
        let first = StudyBlock(id:"class", title:"线性代数", start:day.addingTimeInterval(28800), minutes:100)
        let choices = StudyClock.suggestions(after:day, minutes:45, preferences:StudyPreferences(weekdayMask:1,timeBand:.morning), busy:[first])
        XCTAssertEqual(choices.count,3)
        XCTAssertEqual(choices[0],day.addingTimeInterval(36000))
        XCTAssertEqual(StudyClock.day(choices[1]),"2027-01-04")
        XCTAssertFalse(first.overlaps(first.end,minutes:1))
        XCTAssertTrue(first.overlaps(first.end,minutes:1,buffer:1))
        XCTAssertNil(StudyClock.date("2026-02-29"))
        XCTAssertNil(StudyClock.date("2027-1-01"))
        XCTAssertNotNil(StudyClock.date("2028-02-29"))
        XCTAssertTrue(StudyClock.suggestions(after:day, minutes:181, preferences:StudyPreferences(), busy:[]).isEmpty)
    }

    func testWorkspaceTotalsAdvanceTheNextExercise() throws {
        let json = """
        {"preferences":{"version":1,"focus":"software","weeklyMinutes":120,"timeBand":"ANY","weekdayMask":127},
        "term":0,"today":"2026-12-29","days":[{"day":"2026-12-29","minutes":35},{"day":"2026-12-27","minutes":99}],
        "progress":[{"id":"software-1","state":"DONE","version":3,"durationMinutes":45,"outcome":"成品"},
        {"id":"software-4","state":"ACTIVE","version":4,"durationMinutes":30,
        "startsAt":"2026-12-30T10:00:00+08:00","remindAt":"2026-12-30T09:45:00+08:00"}],
        "recent":[],"totals":[{"id":"software-1","minutes":35,"days":1,"lastDay":"2026-12-29"}]}
        """
        let work = try JSONDecoder().decode(StudyWorkspace.self, from: Data(json.utf8))
        let catalog: StudyCatalog = try resource("StudyTracks")
        XCTAssertEqual(work.thisWeek, [0,35,0,0,0,0,0])
        XCTAssertEqual(work.completed.first?.outcome, "成品")
        XCTAssertEqual(work.status("software-4")?.lead,15)
        XCTAssertEqual(work.next(in:try XCTUnwrap(catalog.tracks.first))?.id,"software-4")
        XCTAssertNil(work.status("software-1")?.obligation)
    }
}
