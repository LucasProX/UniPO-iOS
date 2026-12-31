import Foundation
import XCTest
@testable import UniPOCore

final class RoomWindowTests: XCTestCase {
    func testOriginalMustBeLiveAndTheWindowMustRemainInOneGroup() throws {
        func make(_ input: [[String:Any]]) throws -> RoomWindow {
            let bytes = try JSONSerialization.data(withJSONObject:["focus":2,"items":input,"earlier":true,"later":true])
            return try JSONDecoder().decode(RoomWindow.self,from:bytes).checked(group:99,message:2)
        }
        let first = CampusGroupTests.jsonLine(1), focus = CampusGroupTests.jsonLine(2), next = CampusGroupTests.jsonLine(3)
        var deleted = focus
        deleted["withdrawn"] = true
        let correct = try make([first,focus,next])
        XCTAssertEqual(correct.original?.id,2)
        XCTAssertEqual(correct.before,1)
        XCTAssertEqual(correct.after,3)
        XCTAssertThrowsError(try make([focus,first]))
        XCTAssertThrowsError(try make([focus,focus]))
        XCTAssertThrowsError(try make([first,next]))
        XCTAssertThrowsError(try make([first,deleted]))
        XCTAssertThrowsError(try make([first,focus,CampusGroupTests.jsonLine(3,group:40)]))
        XCTAssertThrowsError(try correct.checked(group:99,message:1))
    }
}
