import XCTest
@testable import DeskRaidInputKit

/// Move-only lane: proves the package is importable and its pure pieces behave.
final class InputKitSmokeTests: XCTestCase {
    func testSyntheticInputSourcePID() {
        XCTAssertFalse(SyntheticInput.isSynthetic(sourcePID: 0))
        XCTAssertTrue(SyntheticInput.isSynthetic(sourcePID: 4242))
    }

    func testGestureCounterQuietGap() {
        var counter = GestureCounter()
        XCTAssertTrue(counter.counts(.gesture, at: 0))
        XCTAssertFalse(counter.counts(.gesture, at: 0.1))
        XCTAssertTrue(counter.counts(.gesture, at: 1.0))
    }
}
