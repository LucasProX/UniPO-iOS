import Foundation
import XCTest
@testable import UniPOCore

final class IntroductionTests: XCTestCase {
    func testIntroductionDoesNotOpenAsAStandardCardOrDeepLink() throws {
        let space="89abcdef12345670"
        let code=String(repeating:"Ab-_08Bc",count:4)
        let ticket=StudentIntroduction(code:code,expiresAt:"2026-12-29T10:00:00+08:00",lifetimeSeconds:300)
        let link=try XCTUnwrap(ticket.display(space:space))
        XCTAssertTrue(StudentIntroduction.read(link,space:space) == code)
        XCTAssertNil(StudentIntroduction.read(link,space:"sample"))
        XCTAssertNil(StudentIntroduction.read(link,space:String(space.reversed())))
        for bad in [link+"/",link+"\n",link+"?x",link+"#a",link.replacingOccurrences(of:"-",with:"%")] {
            XCTAssertNil(StudentIntroduction.read(bad,space:space))
        }
        XCTAssertNil(CampusCard.resolve(link,space:space))
        XCTAssertNil(CampusLink(url:try XCTUnwrap(URL(string:link))))
        XCTAssertNil(StudentIntroduction(code:code,expiresAt:"",lifetimeSeconds:301).display(space:space))
    }
}
