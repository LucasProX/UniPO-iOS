import XCTest
@testable import UniPOCore

final class CampusLoginTests: XCTestCase {
    func testPublicNameDoesNotFallBackToLoginIdentifiers() {
        var draft = RegistrationNickname()
        XCTAssertTrue(draft.suggestion.dropLast(6).hasSuffix("同学"))
        XCTAssertTrue(draft.suggestion.suffix(6).allSatisfy(\.isNumber))
        let replacement = RegistrationNickname(previous:draft.suggestion)
        XCTAssertNotEqual(replacement.suggestion.prefix(2), draft.suggestion.prefix(2))
        draft.entry = "+86 130 0000 0000"
        XCTAssertNotNil(draft.warning(phone:"13000000000"))
        draft.entry = "  \n"
        XCTAssertEqual(draft.resolved, draft.suggestion)
        for legacy in ["", " 13000000000 ", "+86 130 0000 0000", "同学9876", "person@example.invalid", "abc＠school.cn"] {
            XCTAssertEqual(draft.onboardingName(legacy), draft.suggestion)
        }
        XCTAssertEqual(draft.onboardingName("同学123456789"), "同学123456789")
        draft.entry = "   云朵与小风 \n"
        XCTAssertEqual(draft.resolved, "云朵与小风")
        XCTAssertTrue(draft.isValid)
        draft.entry = String(repeating: "🎨", count: 21)
        XCTAssertFalse(draft.isValid)
    }

    func testChinaMobileContactPastesAndFullWidthKeyboard() {
        for input in ["+86 (130) 0000-0000","0086 130 0000 0000","86 13000000000",
                      "＋８６ １３０ ００００ ００００","130　0000　0000"] {
            let number = CampusLogin.mobileInput(input)
            XCTAssertEqual(number,"13000000000")
            XCTAssertTrue(CampusLogin.isMobile(number))
        }
        XCTAssertEqual(CampusLogin.codeInput("０１２３"),"0123")
        XCTAssertEqual(CampusLogin.codeInput("0 1 2 3"),"0123")
    }

    func testInvalidPasteDoesNotBecomeADifferentValidNumber() {
        for raw in ["","130000000000","13000000000,15000000000","+1 13000000000",
                    "13a000000000","12000000000","23000000000","1300000000"] {
            XCTAssertFalse(CampusLogin.isMobile(CampusLogin.mobileInput(raw)))
        }
    }

    func testResendWindowCatchesUpAfterSleepWithoutWallClockDependency() {
        let start = ContinuousClock.now
        let window = SmsResendWindow(now:start)
        XCTAssertEqual(window.remaining(at:start),60)
        XCTAssertEqual(window.remaining(at:start.advanced(by:.milliseconds(999))),60)
        XCTAssertEqual(window.remaining(at:start.advanced(by:.milliseconds(59_001))),1)
        XCTAssertEqual(window.remaining(at:start.advanced(by:.seconds(60))),0)
        XCTAssertEqual(window.remaining(at:start.advanced(by:.seconds(3600))),0)
    }
}
