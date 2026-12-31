import Foundation
import XCTest
@testable import UniPOCore

@MainActor
final class LaunchNoticeTests: XCTestCase {
    private let inbox = LaunchNoticeInbox(center: NotificationCenter())

    func testStaleLessonTapIsInvalidAfterMoveWhileUnaffectedTeachingWeeksSurvive() async throws {
        let course = CampusCourse(name:"中国近代史",place:"机房",day:1,weeks:[2,3],teacher:"陈老师",lead:15)
        let term = CampusTerm(name:"冬季",start:"2026-12-28",length:5,courses:[course])
        let first = try XCTUnwrap(term.lessons(week:2).first)
        let ticket = LessonTicket(owner:8,school:3,lesson:first)
        let later = LessonTicket(owner:8,school:3,lesson:try XCTUnwrap(term.lessons(week:3).first))
        let id = "unipo.course." + first.id
        XCTAssertEqual(LaunchNotice(identifier:id,info:ticket.payload),.lesson(ticket))
        XCTAssertNil(LaunchNotice(identifier:id + ".other",info:ticket.payload))
        XCTAssertFalse(ticket.payload.values.contains(course.name))
        XCTAssertFalse(ticket.payload.values.contains(course.teacher))
        XCTAssertFalse(ticket.payload.values.contains(course.place))
        XCTAssertTrue(ticket.current(owner:8,school:3,term:term))
        XCTAssertFalse(ticket.current(owner:8,school:2,term:term))
        XCTAssertFalse(ticket.current(owner:9,school:3,term:term))
        var moved = course
        moved.day = 2; moved.first = 3; moved.last = 4; moved.weeks = [2]
        let next = try term.editing(course.id,onlyWeek:2,replacement:moved)
        XCTAssertFalse(ticket.current(owner:8,school:3,term:next))
        XCTAssertTrue(later.current(owner:8,school:3,term:next))
        var earlier = next
        earlier.courses[0].lead = 5
        XCTAssertFalse(later.current(owner:8,school:3,term:earlier))
        inbox.receive(.lesson(ticket),viewer:nil,recovering:true)
        XCTAssertNil(inbox.take(viewer:3,recovering:false,ready:true))
    }

    func testOnlyKnownLocalDestinationsAndExactOwnersAreAccepted() async {
        let request = "unipo.course.reminder"
        XCTAssertEqual(LaunchNotice(identifier: request, info: ["courseOwner":"0"]),
                       .course(owner:0, destination:"schedule"))
        for view in ["calendar", "countdown", "jobs", "schedule"] {
            XCTAssertEqual(LaunchNotice(identifier:request, info:["courseOwner":"97", "localDestination":view]),
                           .course(owner:97, destination:view))
        }
        for owner in ["-1", "001", "", "no"] {
            XCTAssertNil(LaunchNotice(identifier: request, info:["courseOwner":owner]))
        }
        XCTAssertNil(LaunchNotice(identifier: request, info:["courseOwner":"97", "localDestination":"unknown"]))
        XCTAssertNil(LaunchNotice(identifier: request, info:["courseOwner":"97", "localDestination":true]))
        XCTAssertNil(LaunchNotice(identifier: request, info:["conversationId":"9"]))
    }

    func testPushAcceptsBothCurrentEnvelopesAndOnlyPositiveIDs() async {
        XCTAssertEqual(LaunchNotice(identifier:"remote", info:["conversationId":"3"]), .conversation(3))
        XCTAssertEqual(LaunchNotice(identifier:"remote", info:["data":["conversationId":"8"]]), .conversation(8))
        for value in ["0", "-1", " 9", "4.0", "12a", "9223372036854775808"] {
            XCTAssertNil(LaunchNotice(identifier:"remote", info:["conversationId":value]))
        }
    }

    func testColdStartDoesNotLoseAReceiptBeforeObserversOrRecovery() async {
        inbox.receive(.conversation(45), viewer:nil, recovering:true)
        XCTAssertNil(inbox.take(viewer:nil, recovering:true, ready:true))
        XCTAssertNil(inbox.take(viewer:8, recovering:false, ready:false))
        XCTAssertEqual(inbox.take(viewer:8, recovering:false, ready:true), .conversation(45))
        XCTAssertNil(inbox.take(viewer:8, recovering:false, ready:true))
    }

    func testAnOfferCannotMoveFromAFormerViewerToANewLogin() async {
        inbox.receive(.conversation(45), viewer:8, recovering:false)
        XCTAssertNil(inbox.take(viewer:9, recovering:false, ready:true))
        XCTAssertNil(inbox.take(viewer:8, recovering:false, ready:true))
        inbox.receive(.conversation(45), viewer:nil, recovering:true)
        XCTAssertNil(inbox.take(viewer:8, recovering:false, ready:false))
        XCTAssertNil(inbox.take(viewer:9, recovering:false, ready:true))
        inbox.receive(.conversation(45), viewer:nil, recovering:true)
        XCTAssertNil(inbox.take(viewer:nil, recovering:false, ready:true))
        XCTAssertNil(inbox.take(viewer:8, recovering:false, ready:true))
    }

    func testGuestRemindersStayWithGuestsAndLaterTapsSupersedeEarlierOnes() async {
        let course = LaunchNotice.course(owner:0, destination:"calendar")
        inbox.receive(course, viewer:nil, recovering:false)
        inbox.receive(.conversation(45), viewer:nil, recovering:false)
        XCTAssertEqual(inbox.take(viewer:nil, recovering:false, ready:true), course)
        inbox.receive(course, viewer:nil, recovering:true)
        XCTAssertNil(inbox.take(viewer:8, recovering:false, ready:true))
        inbox.receive(.course(owner:8, destination:"jobs"), viewer:nil, recovering:true)
        XCTAssertNil(inbox.take(viewer:9, recovering:false, ready:true))
        inbox.receive(.conversation(8), viewer:9, recovering:false)
        inbox.receive(.conversation(18), viewer:9, recovering:false)
        XCTAssertEqual(inbox.take(viewer:9, recovering:false, ready:true), .conversation(18))
        inbox.receive(.conversation(8), viewer:9, recovering:false)
        inbox.discard()
        XCTAssertNil(inbox.take(viewer:9, recovering:false, ready:true))
    }
}
