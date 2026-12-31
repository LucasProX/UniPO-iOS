import Foundation
import XCTest
@testable import UniPOCore

final class SocialPassportTests: XCTestCase {
    func testAnonymousAuthorsAndPrivateAssignmentsCannotDecorateNames() throws {
        func plate(_ uid:String,_ role:String,_ label:String,scope:String = "学院") throws -> StudentPlate {
            let data:[String:Any] = ["uid":uid,"level":4,"badge":"LUNA","badgeTitle":"满月",
                "verified":["role":role,"roleLabel":label,"organization":"大学篮球社","scope":scope,
                            "expiresAt":"2099-01-01T00:00:00+08:00"]]
            return try JSONDecoder().decode(StudentPlate.self,from:JSONSerialization.data(withJSONObject:data))
        }
        for identifier in ["00000000","","  "," 00000000 "] {
            let hidden = try plate(identifier,"CLUB_LEAD","社团会长")
            XCTAssertNil(hidden.visibleLevel)
            XCTAssertNil(hidden.visiblePin)
            XCTAssertNil(hidden.seal())
        }
        XCTAssertNil(try plate("1","LETTER_REVIEWER","表白墙审核员").seal())
        XCTAssertNil(try plate("1","ADMIN","管理员").seal())
        XCTAssertNil(try plate("1","CLUB_LEAD","校方代表").seal())
        XCTAssertNil(try plate("1","CLUB_LEAD","社团会长",scope:" ").seal())
        let visible = try plate("1","CLUB_LEAD","社团会长")
        XCTAssertEqual(visible.seal()?.role,"CLUB_LEAD")
        XCTAssertEqual(visible.visiblePin?.art,"pin_luna_tiny")
        XCTAssertEqual(visible.visibleLevel,4)
    }

    func testUnknownAndMissingPinDetailsDoNotLoadArbitraryArtwork() throws {
        for raw in [#"{"uid":"1","level":0,"badge":"DAWN"}"#,
                    #"{"uid":"2","level":101,"badge":"OTHER","badgeTitle":"未知"}"#,
                    #"{"uid":"3","badge":"LUNA","badgeTitle":" "}"#] {
            let card = try JSONDecoder().decode(StudentPlate.self,from:Data(raw.utf8))
            XCTAssertNil(card.visiblePin)
            XCTAssertNil(card.visibleLevel)
        }
    }

    func testCredentialExpiresAndPublicCardsMayBeBare() throws {
        let raw=#"{"uid":"8571","verified":{"role":"MAJOR_REP","roleLabel":"专业联络人","organization":"秋季交流会","scope":"英语","expiresAt":"2027-03-10T12:00:00+08:00"}}"#
        let card=try JSONDecoder().decode(StudentPlate.self,from:Data(raw.utf8))
        XCTAssertNil(card.badge)
        XCTAssertNil(card.level)
        let expiry=try XCTUnwrap(ActivityTime.parse("2027-03-10T04:00:00Z"))
        XCTAssertNotNil(card.seal(on:expiry.addingTimeInterval(-1)))
        XCTAssertNil(card.seal(on:expiry))
    }
    func testLookupBatches() {
        let ids=(0..<119).map { "uid\($0)" }
        let result=StudentPlate.batches(ids+["","00000000","uid0"])
        XCTAssertEqual(result.map(\.count),[50,50,19])
        XCTAssertEqual(result.flatMap{$0},ids)
    }
    func testAttendanceMonthUsesCampusTime() throws {
        let month=try XCTUnwrap(AttendanceMonth.month("2024-03",adding:-1))
        XCTAssertEqual(month.key,"2024-02")
        XCTAssertEqual(month.days.count,29)
        XCTAssertEqual(month.offset,3)
        XCTAssertEqual(AttendanceMonth.month("2026-12",adding:1)?.key,"2027-01")
        XCTAssertNil(AttendanceMonth.month("2026-13"))
        XCTAssertNil(AttendanceMonth.month("2000-01",adding:-1))
    }
    func testNearestMilestonesUseCurrentStreakAndIncludeTies() throws {
        func example(_ total: Int, _ streak: Int, _ checked: Bool) throws -> SocialPassport {
            let raw = #"""
            {"card":{"uid":"1"},"level":3,"xp":165,"nextLevelXp":660,"today":"2026-12-30","month":"2026-12",
             "checkedInToday":\#(checked),"streak":\#(streak),"totalDays":\#(total),"bestStreak":6,
             "days":[],"credentials":[],"selectedPin":"AUTO","showLevel":true,"version":3,"pins":[
             {"code":"BUD","title":"萌芽","metric":"DAYS","required":7,"earned":\#(total>=7)},
             {"code":"WEEK","title":"星火","metric":"STREAK","required":7,"earned":false},
             {"code":"TIDE","title":"潮汐","metric":"DAYS","required":30,"earned":false}]}
            """#
            return try JSONDecoder().decode(SocialPassport.self,from:Data(raw.utf8))
        }
        XCTAssertEqual(try example(6,6,false).nearestPins.map(\.code), ["BUD","WEEK"])
        XCTAssertEqual(try example(6,6,true).goalMessage, "明天签到可获得「萌芽」、「星火」")
        XCTAssertEqual(try example(29,0,false).goalMessage, "今天签到可获得「潮汐」")
        XCTAssertEqual(try example(26,0,true).goalMessage, "再签到 4 天可获得「潮汐」")
        XCTAssertEqual(try example(18,3,true).goalMessage, "再连续签到 4 天可获得「星火」")
    }

    func testHiddenBadgeAndProgress() throws {
        let raw=#"{"card":{"uid":"123"},"level":3,"xp":165,"nextLevelXp":660,"today":"2026-11-09","month":"2026-11","checkedInToday":true,"streak":5,"totalDays":16,"bestStreak":6,"days":[],"credentials":[],"pins":[{"code":"WEEK","title":"星火","metric":"STREAK","required":7,"earned":false}],"selectedPin":"NONE","showLevel":false,"version":4}"#
        let p=try JSONDecoder().decode(SocialPassport.self,from:Data(raw.utf8))
        XCTAssertNil(p.currentPin)
        XCTAssertEqual(p.ratio,0.25)
        XCTAssertEqual(p.pins.first?.remaining(total:p.totalDays,streak:p.streak),2)
        XCTAssertTrue(p.display.payload["selectedGrant"] is NSNull)
        XCTAssertEqual(p.display.payload["version"] as? Int,4)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(p.display.payload))
    }
}
