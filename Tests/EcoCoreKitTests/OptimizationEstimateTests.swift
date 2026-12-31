import XCTest
@testable import EcoCoreKit

final class OptimizationEstimateTests: XCTestCase {
    private func hardware(p: Int = 8, e: Int = 2) -> HardwareProfile {
        HardwareProfile.makeForTesting(chip: "Apple M1 Pro", p: p, e: e, memGB: 32)
    }

    private func cores(pUsage: [Double], eUsage: [Double]) -> [CoreSample] {
        var result: [CoreSample] = []
        var index = 0
        for usage in pUsage {
            result.append(CoreSample(index: index, isEfficiency: false, usage: usage))
            index += 1
        }
        for usage in eUsage {
            result.append(CoreSample(index: index, isEfficiency: true, usage: usage))
            index += 1
        }
        return result
    }

    private func battery(power: Double?, remaining: Int?, external: Bool = false, charging: Bool = false) -> BatterySnapshot {
        BatterySnapshot(
            percentage: 70,
            rawCurrentCapacity: 3000,
            fullChargeCapacity: 4500,
            designCapacity: 6000,
            health: 0.75,
            cycleCount: 600,
            isExternalPower: external,
            isCharging: charging,
            isFullyCharged: false,
            voltage: 12.0,
            amperage: -1.0,
            powerWatts: power,
            remainingMinutes: remaining,
            minutesToFull: nil
        )
    }

    private func status(mode: EcoMode, managed: Int = 20, paused: Bool = false) -> EngineStatus {
        EngineStatus(mode: mode, managedProcessCount: managed, isAudioGlobalPause: paused)
    }

    func testOffModeEstimatesNothing() {
        let estimate = OptimizationEstimator.estimate(
            mode: .off,
            hardware: hardware(),
            cores: cores(pUsage: [1, 1, 1, 1, 0, 0, 0, 0], eUsage: [1, 1]),
            battery: battery(power: 10, remaining: 100),
            status: status(mode: .off)
        )
        XCTAssertEqual(estimate.savedWatts, 0)
        XCTAssertFalse(estimate.isActive)
        XCTAssertNil(estimate.runtimeGainPercent)
        XCTAssertNil(estimate.runtimeGainMinutes)
        XCTAssertEqual(estimate.efficiencyCoreLoad, 2.0, accuracy: 0.001)
        XCTAssertEqual(estimate.performanceCoreLoad, 4.0, accuracy: 0.001)
    }

    func testEfficiencyEstimateUsesEfficiencyCoreLoadAndRuntimeFormula() {
        let estimate = OptimizationEstimator.estimate(
            mode: .efficiency,
            hardware: hardware(),
            cores: cores(pUsage: Array(repeating: 0.25, count: 8), eUsage: [0.5, 0.5]),
            battery: battery(power: 10, remaining: 100),
            status: status(mode: .efficiency)
        )
        XCTAssertTrue(estimate.isActive)
        // 1.0 busy E-core equivalent × 0.65 W
        XCTAssertEqual(estimate.savedWatts, 0.65, accuracy: 0.001)
        // 0.65 / (10 - 0.65) = 6.95%
        XCTAssertEqual(estimate.runtimeGainPercent ?? 0, 6.95, accuracy: 0.05)
        XCTAssertEqual(estimate.runtimeGainMinutes, 7)
    }

    func testEfficiencyLoadClampsToPhysicalCoreCount() {
        let estimate = OptimizationEstimator.estimate(
            mode: .efficiency,
            hardware: hardware(),
            cores: cores(pUsage: [], eUsage: [1, 1, 1]), // malformed extra sample
            battery: battery(power: 9, remaining: 60),
            status: status(mode: .efficiency)
        )
        XCTAssertEqual(estimate.savedWatts, 1.3, accuracy: 0.001)
    }

    func testAudioPauseAndNonEfficiencyMachinesSaveZero() {
        let paused = OptimizationEstimator.estimate(
            mode: .efficiency,
            hardware: hardware(),
            cores: cores(pUsage: [0.5], eUsage: [1, 1]),
            battery: battery(power: 10, remaining: 100),
            status: status(mode: .efficiency, paused: true)
        )
        XCTAssertEqual(paused.savedWatts, 0)
        XCTAssertFalse(paused.isActive)
        XCTAssertNil(paused.runtimeGainPercent)

        let intel = OptimizationEstimator.estimate(
            mode: .efficiency,
            hardware: hardware(p: 8, e: 0),
            cores: [],
            battery: battery(power: 10, remaining: 100),
            status: status(mode: .efficiency)
        )
        XCTAssertEqual(intel.savedWatts, 0)
        XCTAssertFalse(intel.isActive)
        XCTAssertNil(intel.runtimeGainPercent)
    }

    func testNoRuntimeGainWhileOnACPower() {
        let ac = OptimizationEstimator.estimate(
            mode: .extreme,
            hardware: hardware(),
            cores: cores(pUsage: [0.2], eUsage: [0.8, 0.7]),
            battery: battery(power: 25, remaining: 120, external: true, charging: true),
            status: status(mode: .extreme)
        )
        XCTAssertGreaterThan(ac.savedWatts, 0)
        XCTAssertNil(ac.runtimeGainPercent, "adapter power includes charging and is not used for runtime claims")
        XCTAssertNil(ac.runtimeGainMinutes)
    }

    func testRuntimeGainNeverExceeds35PercentOfLiveDraw() {
        let estimate = OptimizationEstimator.estimate(
            mode: .efficiency,
            hardware: hardware(p: 8, e: 4),
            cores: cores(pUsage: [], eUsage: [1, 1, 1, 1]),
            battery: battery(power: 1.0, remaining: 60),
            status: status(mode: .efficiency)
        )
        // 4 × 0.65 = 2.6 W raw, bounded to 0.35 W
        XCTAssertEqual(estimate.savedWatts, 2.6, accuracy: 0.001)
        XCTAssertEqual(estimate.runtimeGainPercent ?? 0, 0.35 / 0.65 * 100, accuracy: 0.1)
    }
}
