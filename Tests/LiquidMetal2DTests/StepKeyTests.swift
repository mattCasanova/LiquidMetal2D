import XCTest
@testable import LiquidMetal2D

/// The step sampler slot channels use: holds, nothing before the first key,
/// the later of two keys at one time.
final class StepKeyTests: XCTestCase {

    private let keys = [
        StepKey(time: 0.2, value: "a"),
        StepKey(time: 0.5, value: "b"),
        StepKey(time: 0.5, value: "c"),
        StepKey(time: 0.8, value: "d"),
    ]

    func testNothingBeforeTheFirstKey() {
        XCTAssertNil(keys.sampleStep(at: 0.1))
        XCTAssertNil(keys.sampleStep(at: -1))
        XCTAssertNil([StepKey<Int>]().sampleStep(at: 1))
    }

    func testAKeyHoldsFromItsTimeUntilTheNext() {
        XCTAssertEqual(keys.sampleStep(at: 0.2), "a")
        XCTAssertEqual(keys.sampleStep(at: 0.49), "a")
        XCTAssertEqual(keys.sampleStep(at: 0.8), "d")
        XCTAssertEqual(keys.sampleStep(at: 9), "d")
    }

    func testTheLaterOfTwoSameTimeKeysWins() {
        XCTAssertEqual(keys.sampleStep(at: 0.5), "c")
        XCTAssertEqual(keys.sampleStep(at: 0.6), "c")
    }

    func testSortedCheckAllowsEqualTimes() {
        XCTAssertTrue(keys.isSortedByTime())
        XCTAssertTrue([StepKey<Int>]().isSortedByTime())
        XCTAssertFalse([StepKey(time: 1, value: 0), StepKey(time: 0.5, value: 1)].isSortedByTime())
    }
}
