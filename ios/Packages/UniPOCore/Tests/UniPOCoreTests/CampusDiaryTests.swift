import Foundation
import XCTest
@testable import UniPOCore

final class CampusDiaryTests: XCTestCase {
    @MainActor func testTimeoutViewerChangeAndInvalidation() async {
        let row = CampusAppointment(source: .activity, key:"2", title:"演讲", at:Date())
        let diary = CampusDiary(timeout: 60_000_000) { source in
            if source == .activity { return [row] }
            if source == .meetup { try await Task.sleep(nanoseconds: 3_000_000_000) }
            throw URLError(.notConnectedToInternet)
        }
        await diary.reload(scope:"one",sources:[.meetup,.activity,.practice]) { true }
        XCTAssertEqual(diary.agenda.rows, [row])
        XCTAssertEqual(diary.agenda.unavailable,[.meetup,.practice])
        XCTAssertNotNil(diary.warning)
        await diary.reload(scope:"two",sources:[.practice]) { true }
        XCTAssertTrue(diary.agenda.rows.isEmpty)
        await diary.reload(scope:"two",sources:[.activity]) { false }
        XCTAssertTrue(diary.agenda.rows.isEmpty)
        XCTAssertFalse(diary.loading)
        XCTAssertNil(diary.warning)
    }
}
