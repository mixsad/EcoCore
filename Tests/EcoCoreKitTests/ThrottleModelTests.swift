import XCTest
@testable import EcoCoreKit

final class CoreThrottleModelTests: XCTestCase {
    func testStaysWithinSingleCoreBudget() {
        var model = CoreThrottleModel(cores: 1.0, maxDebtMs: 800)
        for _ in 0..<20 {
            XCTAssertFalse(model.tick(cpuDeltaMs: 95, elapsedMs: 100))
        }
        XCTAssertEqual(model.debtMs, 0, accuracy: 0.0001)
    }

    func testFourCoresOfDemandTriggersStop() {
        var model = CoreThrottleModel(cores: 1.0, maxDebtMs: 800)
        // 100 ms wall time, 400 ms CPU time on a 1-core budget → 300 ms debt.
        XCTAssertTrue(model.tick(cpuDeltaMs: 400, elapsedMs: 100))
        XCTAssertEqual(model.debtMs, 300, accuracy: 0.001)
    }

    func testStoppedProcessRecoversOnceBudgetRepaysDebt() {
        var model = CoreThrottleModel(cores: 1.0, maxDebtMs: 800)
        XCTAssertTrue(model.tick(cpuDeltaMs: 400, elapsedMs: 100)) // debt 300
        XCTAssertTrue(model.tick(cpuDeltaMs: 0, elapsedMs: 100))   // debt 200
        XCTAssertTrue(model.tick(cpuDeltaMs: 0, elapsedMs: 100))   // debt 100
        XCTAssertFalse(model.tick(cpuDeltaMs: 0, elapsedMs: 100))  // debt 0 → resume
        XCTAssertEqual(model.debtMs, 0, accuracy: 0.001)
    }

    func testDebtIsClampedToMaxDebt() {
        var model = CoreThrottleModel(cores: 1.0, maxDebtMs: 800)
        XCTAssertTrue(model.tick(cpuDeltaMs: 10_000, elapsedMs: 10))
        XCTAssertEqual(model.debtMs, 800, accuracy: 0.001)
    }

    func testDebtNeverGoesNegative() {
        var model = CoreThrottleModel(cores: 1.0, maxDebtMs: 800)
        XCTAssertFalse(model.tick(cpuDeltaMs: 5, elapsedMs: 500))
        XCTAssertEqual(model.debtMs, 0, accuracy: 0.0001)
    }

    func testZeroElapsedKeepsPreviousVerdict() {
        var model = CoreThrottleModel()
        XCTAssertFalse(model.tick(cpuDeltaMs: 50, elapsedMs: 0))
        _ = model.tick(cpuDeltaMs: 300, elapsedMs: 50)
        XCTAssertTrue(model.tick(cpuDeltaMs: 0, elapsedMs: 0))
        model.reset()
        XCTAssertEqual(model.debtMs, 0)
        XCTAssertFalse(model.tick(cpuDeltaMs: 0, elapsedMs: 0))
    }

    func testHalfCoreBudgetThrottlesAtHalfUsage() {
        var model = CoreThrottleModel(cores: 0.5, maxDebtMs: 400)
        XCTAssertFalse(model.tick(cpuDeltaMs: 40, elapsedMs: 100))
        XCTAssertTrue(model.tick(cpuDeltaMs: 80, elapsedMs: 100))
    }
}