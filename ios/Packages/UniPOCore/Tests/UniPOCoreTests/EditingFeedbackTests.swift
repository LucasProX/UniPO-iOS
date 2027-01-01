import XCTest
@testable import UniPOCore

final class EditingFeedbackTests: XCTestCase {
    func testCountingTracksTheServiceLimitWithoutBreakingComposedText() {
        let sample = WritingLimit("校园👍", limit: 4)
        XCTAssertEqual(sample.used, 4)
        XCTAssertEqual(sample.ratio, 1)
        XCTAssertFalse(sample.over)
        XCTAssertTrue(sample.approaching)
        let over = WritingLimit("校👩‍💻", limit: 4)
        XCTAssertTrue(over.over)
        XCTAssertEqual(over.remaining, -2)
        XCTAssertEqual(over.ratio, 1)
        XCTAssertEqual(WritingLimit("", limit: 0).ratio, 0)
        XCTAssertFalse(WritingLimit(String(repeating: "字", count: 4900), limit: 5000).approaching)
        XCTAssertTrue(WritingLimit(String(repeating: "字", count: 4920), limit: 5000).approaching)
    }

    func testHeldStepsRespectSmallRangesAndResetOnNewPress() {
        let small = 1...12, large = 0...250
        XCTAssertEqual(HeldStep.multiplier(at: 3, step: 1, in: small), 1)
        XCTAssertEqual(HeldStep.multiplier(at: 0, step: 1, in: large), 1)
        XCTAssertEqual(HeldStep.multiplier(at: 1, step: 1, in: large), 5)
        XCTAssertEqual(HeldStep.multiplier(at: 2.11, step: 1, in: large), 25)
        XCTAssertEqual(HeldStep.multiplier(at: 12, step: 5, in: large), 5)
        XCTAssertEqual(HeldStep.multiplier(at: .infinity, step: 1, in: large), 1)
        XCTAssertEqual(HeldStep.next(12, direction: 1, step: 1, multiplier: 5, in: large), 15)
        XCTAssertEqual(HeldStep.next(12, direction: -1, step: 1, multiplier: 5, in: large), 10)
        XCTAssertEqual(HeldStep.next(25, direction: -1, step: 1, multiplier: 25, in: large), 0)
        XCTAssertEqual(HeldStep.next(-17, direction: -1, step: 1, multiplier: 5, in: -18...100), -18)
        XCTAssertEqual(HeldStep.next(-17, direction: 1, step: 1, multiplier: 5, in: -18...100), -15)
        XCTAssertEqual(HeldStep.next(11, direction: 1, step: 5, multiplier: 1, in: small), 12)
        XCTAssertEqual(HeldStep.next(9, direction: 1, step: Int.max, multiplier: 5, in: large), 250)
        XCTAssertEqual(HeldStep.next(Int.min, direction: -1, step: 1, multiplier: 1, in: Int.min...0), Int.min)
    }

    func testFilterCountsUseOnlyCurrentItemsAndIncludeZeroPrice() {
        let sample = [ListingSample(condition: "几乎全新", cents: 0), ListingSample(condition: "几乎全新", cents: 851),
                      ListingSample(condition: "全新", cents: 850), ListingSample(condition: "全新", cents: -20)]
        XCTAssertEqual(sample.filter { $0.fits("", cap: nil) }.count, 3)
        XCTAssertEqual(sample.filter { $0.fits("几乎全新", cap: 0) }.count, 1)
        XCTAssertEqual(sample.filter { $0.fits("", cap: 850) }.count, 2)
        XCTAssertEqual(sample.filter { $0.fits("几乎全新", cap: nil) }.count, 2)
        XCTAssertEqual(sample.filter { $0.fits("全新", cap: 0) }.count, 0)
    }
}
