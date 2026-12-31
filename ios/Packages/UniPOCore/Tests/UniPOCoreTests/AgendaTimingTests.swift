import XCTest
@testable import UniPOCore

final class AgendaTimingTests: XCTestCase {
    private let now = ActivityTime.parse("2026-12-30T16:00:00+08:00")!

    func testHalfOpenShanghaiDayOvernightAndMovingBackToStart() throws {
        let start = now.addingTimeInterval(7*3600)
        let midnight = start.addingTimeInterval(3600)
        let end = midnight.addingTimeInterval(3600)
        let next = midnight.addingTimeInterval(8*3600)
        XCTAssertTrue(AgendaTiming.covers(now,from:start,to:midnight))
        XCTAssertFalse(AgendaTiming.covers(next,from:start,to:midnight))
        XCTAssertFalse(AgendaTiming.covers(now,from:start,to:start))
        XCTAssertNil(AgendaTiming.continuation(on:now,from:start,to:end))
        XCTAssertEqual(AgendaTiming.continuation(on:next,from:start,to:end),"持续至 01:00")
        XCTAssertEqual(AgendaTiming.continuation(on:next,from:start,to:midnight.addingTimeInterval(86400)),"全天进行中")
        XCTAssertEqual(AgendaTiming.selectedDay(next,from:start,to:end),next)
        XCTAssertEqual(AgendaTiming.selectedDay(next,from:start,to:midnight),start)
    }

    func testChoiceExpiresWhileAuthorizationIsOpenAndPreservesCustomMinutes() {
        let at = now.addingTimeInterval(15*60+1)
        XCTAssertEqual(AgendaTiming.options(at:at,selected:7,now:now),[0,5,7,10,15])
        let later = now.addingTimeInterval(1)
        XCTAssertNil(AgendaTiming.fire(at:at,lead:15,now:later))
        XCTAssertEqual(AgendaTiming.options(at:at,selected:15,now:later),[0,5,10,15])
        XCTAssertEqual(AgendaTiming.options(at:at,selected:nil,now:later),[0,5,10])
        XCTAssertEqual(AgendaTiming.options(at:at,selected:7,now:at),[7])
        XCTAssertEqual(AgendaTiming.label(7),"提前 7 分钟")
        XCTAssertTrue(AgendaTiming.valid(at:at,lead:nil,now:at))
        XCTAssertFalse(AgendaTiming.valid(at:at,lead:-1,now:now))
        XCTAssertFalse(AgendaTiming.valid(at:at,lead:1440,now:now))
        XCTAssertTrue(AgendaTiming.valid(at:now.addingTimeInterval(86401),lead:1440,now:now))
    }

    func testPlanDateIsIndependentOfLocalMinutesAndReferenceReview() throws {
        let date = now.addingTimeInterval(86400)
        XCTAssertTrue(AgendaTiming.validPlan(date,now:now))
        XCTAssertFalse(AgendaTiming.validPlan(now,now:now))
        let bound = try XCTUnwrap(StudyClock.calendar.date(byAdding:.year,value:5,to:now))
        XCTAssertTrue(AgendaTiming.validPlan(bound,now:now))
        XCTAssertFalse(AgendaTiming.validPlan(bound.addingTimeInterval(1),now:now))
        let target = try XCTUnwrap(AgendaReminders.Target(.guide("cet")))
        var settings = AgendaReminders()
        try settings.set(target,date:date,lead:15,replacing:nil,now:now)
        XCTAssertEqual(settings[target]?.date,date)
        XCTAssertEqual(settings.pending(now:now).first?.at,date.addingTimeInterval(-900))
        XCTAssertThrowsError(try settings.set(target,date:date,lead:0,replacing:nil,now:now))
        XCTAssertEqual(settings[target]?.lead,15)
        let old = settings[target]
        settings.reconcile(target,date:date.addingTimeInterval(3600),active:true)
        XCTAssertThrowsError(try settings.set(target,date:date,lead:nil,replacing:old,now:now))
        XCTAssertEqual(settings[target]?.lead,15)
    }

    func testFinishedBulletinSuspendsButUndoRestoresSameChoiceAndUnavailableDoesNotErase() throws {
        let key = try XCTUnwrap(AgendaReminders.Target(.bulletin("a")))
        let guide = try XCTUnwrap(AgendaReminders.Target(.guide("a")))
        XCTAssertNotEqual(key,guide)
        XCTAssertNil(AgendaReminders.Target(.post(7)))
        let date = now.addingTimeInterval(7200)
        var settings = AgendaReminders()
        try settings.set(key,date:date,lead:15,replacing:nil,now:now)
        try settings.set(guide,date:date,lead:7,replacing:nil,now:now)
        var diary = CampusAgenda()
        diary.receive(.guide,items:nil)
        func entry(_ done:Bool) -> CampusAppointment {
            CampusAppointment(source:.bulletin,key:"a",title:"仅在页面显示",at:date,link:.bulletin("a"),completed:done)
        }
        diary.receive(.bulletin,items:[entry(true)])
        settings.reconcile(diary)
        XCTAssertEqual(settings.pending(now:now).count,1)
        XCTAssertEqual(settings[key]?.lead,15)
        XCTAssertEqual(settings[guide]?.active,true)
        diary.receive(.bulletin,items:[entry(false)])
        settings.reconcile(diary)
        XCTAssertEqual(settings.pending(now:now).count,2)
        XCTAssertEqual(settings.pending(now:now).first?.at,date.addingTimeInterval(-900))
        settings.reconcile(key,date:nil,active:false,forget:true)
        XCTAssertNil(settings[key])
        XCTAssertNil(settings.pending(now:date).first)
    }

    func testPlanAckKeepsLatestCalendarMinutesWhenEditingOnlyNoteOrMovingDate() throws {
        let target = try XCTUnwrap(AgendaReminders.Target(.guide("cert")))
        var settings = AgendaReminders()
        let date = now.addingTimeInterval(86400)
        try settings.set(target,date:date,lead:15,replacing:nil,now:now)
        let original = settings[target]
        try settings.set(target,date:date,lead:37,replacing:original,now:now)
        let newer = settings[target]
        XCTAssertThrowsError(try settings.applyPlan(target,date:date,selected:10,original:original,now:now))
        XCTAssertEqual(settings[target],newer)
        let moved = date.addingTimeInterval(300)
        try settings.applyPlan(target,date:moved,selected:15,original:original,now:now)
        XCTAssertEqual(settings[target]?.lead,37)
        XCTAssertEqual(settings[target]?.date,moved)
        XCTAssertEqual(settings.pending(now:now).first?.at,moved.addingTimeInterval(-37*60))
        try settings.set(target,date:moved,lead:nil,replacing:settings[target],now:now)
        try settings.applyPlan(target,date:moved,selected:15,original:original,now:now)
        XCTAssertNil(settings[target])
        try settings.set(target,date:date,lead:5,replacing:nil,now:now)
        try settings.applyPlan(target,date:nil,selected:nil,original:original,now:now)
        XCTAssertNil(settings[target])
    }

    private func damageStoredReminders(in root: URL) throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "json" { try Data([0]).write(to: url) }
    }

    func testPerDeviceFilesSeparateSchoolAccountServerAndRejectDamagedWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let host = URL(string:"https://one.invalid/api")!
        let foreign = URL(string:"https://two.invalid/api")!
        func file(_ id:Int64,_ school:Int64,_ api:URL) throws -> AgendaReminderFile {
            try XCTUnwrap(AgendaReminderFile(base:api,owner:id,school:school,folder:root))
        }
        XCTAssertNil(AgendaReminderFile(base:host,owner:nil,school:1,folder:root))
        let a = try file(1,20,host), b = try file(1,21,host)
        let second = try file(2,20,host), other = try file(1,20,foreign)
        let target = try XCTUnwrap(AgendaReminders.Target(.guide("cet")))
        for f in [a,b,second,other] {
            XCTAssertNil(try f.load()[target])
            try await f.update { try $0.set(target,date:self.now.addingTimeInterval(3600),lead:10,replacing:nil,now:self.now) }
            XCTAssertEqual(try f.load()[target]?.lead,10)
        }
        try AgendaReminderFile.clear(base:host,owner:1,folder:root)
        XCTAssertNil(try a.load()[target])
        XCTAssertNil(try b.load()[target])
        XCTAssertEqual(try second.load()[target]?.lead,10)
        XCTAssertEqual(try other.load()[target]?.lead,10)
        try damageStoredReminders(in: root)
        do { try await other.update { $0 = AgendaReminders() }; XCTFail("未拒绝覆盖损坏文件") } catch {}
        XCTAssertThrowsError(try other.load())
    }
}
