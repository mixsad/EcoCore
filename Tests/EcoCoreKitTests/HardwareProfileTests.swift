import XCTest
@testable import EcoCoreKit

final class HardwareProfileTests: XCTestCase {
    func testClassifyCoversAllTiersAndFutureChips() {
        let cases: [(String, Int, String, ChipTier)] = [
            ("Apple M1", 4, "M1", .base),
            ("Apple M1 Pro", 2, "M1", .pro),
            ("Apple M1 Max", 2, "M1", .max),
            ("Apple M1 Ultra", 4, "M1", .ultra),
            ("Apple M2 Pro", 4, "M2", .pro),
            ("Apple M3 Max", 4, "M3", .max),
            ("Apple M4 Pro", 4, "M4", .pro),
            ("Apple M5", 4, "M5", .base),
            ("Apple M5 Max", 4, "M5", .max),
            ("Apple M7 Ultra", 6, "M7", .ultra),
            ("Intel(R) Core(TM) i9-9880H CPU @ 2.30GHz", 0, "Intel", .intel),
            ("Some Future CPU", 4, "Unknown", .unknown)
        ]
        for (brand, eff, family, tier) in cases {
            let result = HardwareProfile.classify(chipName: brand, efficiencyCores: eff)
            XCTAssertEqual(result.family, family, brand)
            XCTAssertEqual(result.tier, tier, brand)
        }
    }

    func testM1ProStrategy() {
        let profile = HardwareProfile.makeForTesting(chip: "Apple M1 Pro", p: 8, e: 2, memGB: 32)
        XCTAssertEqual(profile.family, "M1")
        XCTAssertEqual(profile.tier, .pro)
        XCTAssertEqual(profile.totalCores, 10)
        XCTAssertEqual(profile.memorySummary, "32 GB")
        XCTAssertEqual(profile.coreSummary, "8P + 2E")

        let s = profile.strategy
        XCTAssertEqual(s.name, "双核能效簇策略")
        XCTAssertTrue(s.supportsEfficiencyCluster)
        XCTAssertEqual(s.foregroundBudgetCores, 1.0)
        XCTAssertEqual(s.maxDebtMs, 800)
        XCTAssertEqual(s.heartbeatPeriod, 1.2, accuracy: 0.001)
        XCTAssertEqual(s.heartbeatPulse, 0.15, accuracy: 0.001)
        XCTAssertEqual(s.scanInterval, 2.0, accuracy: 0.001)
        XCTAssertTrue(s.efficiencyNote.contains("2 个能效核"))
        XCTAssertTrue(s.recommendation.contains("极致单核"))
    }

    func testMoreEfficiencyCoresGetRelaxedCadence() {
        let m2pro4e = HardwareProfile.makeForTesting(chip: "Apple M2 Pro", p: 8, e: 4, memGB: 16).strategy
        XCTAssertEqual(m2pro4e.name, "四核能效簇策略")
        XCTAssertEqual(m2pro4e.heartbeatPeriod, 1.4, accuracy: 0.001)
        XCTAssertEqual(m2pro4e.heartbeatPulse, 0.15, accuracy: 0.001)
        XCTAssertEqual(m2pro4e.scanInterval, 1.5, accuracy: 0.001, "12+ cores rescan faster")

        let m2base = HardwareProfile.makeForTesting(chip: "Apple M2", p: 4, e: 4, memGB: 16).strategy
        XCTAssertEqual(m2base.name, "四核能效簇策略")
        XCTAssertEqual(m2base.scanInterval, 2.0, accuracy: 0.001, "8 cores keep the calmer scan cadence")

        let m3pro6e = HardwareProfile.makeForTesting(chip: "Apple M3 Pro", p: 6, e: 6, memGB: 36).strategy
        XCTAssertEqual(m3pro6e.name, "宽能效簇策略")
        XCTAssertEqual(m3pro6e.heartbeatPeriod, 1.6, accuracy: 0.001)
        XCTAssertEqual(m3pro6e.heartbeatPulse, 0.16, accuracy: 0.001)
        XCTAssertEqual(m3pro6e.scanInterval, 1.5, accuracy: 0.001)

        let m1ultra = HardwareProfile.makeForTesting(chip: "Apple M1 Ultra", p: 16, e: 4, memGB: 64).strategy
        XCTAssertEqual(m1ultra.name, "四核能效簇策略")
        XCTAssertEqual(m1ultra.scanInterval, 1.5, accuracy: 0.001)
        XCTAssertEqual(m1ultra.foregroundBudgetCores, 1.0)
        XCTAssertEqual(m1ultra.maxDebtMs, 800)
    }

    func testIntelFallsBackToBackgroundQoS() {
        let profile = HardwareProfile.makeForTesting(chip: "Intel(R) Core(TM) i9-9880H CPU @ 2.30GHz", p: 8, e: 0, memGB: 16)
        XCTAssertEqual(profile.family, "Intel")
        XCTAssertEqual(profile.tier, .intel)
        XCTAssertEqual(profile.coreSummary, "8 核")
        let s = profile.strategy
        XCTAssertEqual(s.name, "后台 QoS 策略")
        XCTAssertFalse(s.supportsEfficiencyCluster)
        XCTAssertEqual(s.foregroundBudgetCores, 1.0)
        XCTAssertEqual(s.heartbeatPeriod, 1.0, accuracy: 0.001)
        XCTAssertEqual(s.heartbeatPulse, 0.12, accuracy: 0.001)
        XCTAssertEqual(s.scanInterval, 2.0, accuracy: 0.001)
        XCTAssertTrue(s.efficiencyNote.contains("后台 QoS"))
    }

    func testExtremeBudgetIsAlwaysOneCoreAcrossAllMachines() {
        let chips: [(String, Int, Int)] = [
            ("Apple M1", 4, 4), ("Apple M1 Pro", 8, 2), ("Apple M1 Max", 8, 2),
            ("Apple M1 Ultra", 16, 4), ("Apple M2 Pro", 8, 4), ("Apple M3 Max", 12, 4),
            ("Apple M4 Pro", 14, 4), ("Apple M5", 4, 4), ("Intel Xeon", 8, 0)
        ]
        for (chip, p, e) in chips {
            let s = HardwareProfile.makeForTesting(chip: chip, p: p, e: e, memGB: 16).strategy
            XCTAssertEqual(s.foregroundBudgetCores, 1.0, chip)
            XCTAssertEqual(s.maxDebtMs, 800, chip)
            XCTAssertGreaterThan(s.heartbeatPulse, 0, chip)
            XCTAssertLessThan(s.heartbeatPulse, s.heartbeatPeriod, chip)
            XCTAssertGreaterThanOrEqual(s.scanInterval, 1.5, chip)
        }
    }

    func testMemorySummaryCoversEveryMacMemoryConfiguration() {
        let cases: [(UInt64, String)] = [
            (8, "8 GB"), (16, "16 GB"), (18, "18 GB"), (24, "24 GB"),
            (32, "32 GB"), (36, "36 GB"), (48, "48 GB"), (64, "64 GB"),
            (96, "96 GB"), (128, "128 GB")
        ]
        for (gb, expected) in cases {
            let profile = HardwareProfile.makeForTesting(chip: "Apple M4 Pro", p: 8, e: 4, memGB: gb)
            XCTAssertEqual(profile.memorySummary, expected)
            XCTAssertEqual(profile.memoryBytes, gb * 1_073_741_824)
        }
    }

    func testHyperThreadedIntelReportsPhysicalCores() {
        let profile = HardwareProfile.makeForTesting(
            chip: "Intel(R) Core(TM) i9-9880H CPU @ 2.30GHz",
            p: 16, e: 0, memGB: 16, physicalCores: 8
        )
        XCTAssertEqual(profile.totalCores, 16, "sampler still tracks every logical CPU")
        XCTAssertEqual(profile.physicalCores, 8)
        XCTAssertEqual(profile.coreSummary, "8 核")
        XCTAssertFalse(profile.strategy.supportsEfficiencyCluster)
    }

    func testLiveProfileMatchesTopology() {
        let topology = CoreTopology.current()
        let profile = HardwareProfile.current(topology: topology)
        XCTAssertEqual(profile.performanceCores, topology.performanceCores)
        XCTAssertEqual(profile.efficiencyCores, topology.efficiencyCores)
        XCTAssertEqual(profile.totalCores, topology.totalCores)
        XCTAssertEqual(profile.physicalCores, topology.physicalCores)
        XCTAssertGreaterThan(profile.memoryBytes, 1_000_000_000)
        XCTAssertFalse(profile.osVersion.isEmpty)
        XCTAssertEqual(profile.strategy.efficiencyCores, topology.efficiencyCores)

        if topology.chipName.contains("Apple M1 Pro") {
            XCTAssertEqual(profile.family, "M1")
            XCTAssertEqual(profile.tier, .pro)
        }
    }
}

extension HardwareProfile {
    static func makeForTesting(
        chip: String, p: Int, e: Int, memGB: UInt64, physicalCores: Int? = nil
    ) -> HardwareProfile {
        let classified = classify(chipName: chip, efficiencyCores: e)
        return HardwareProfile(
            chipName: chip,
            family: classified.family,
            tier: classified.tier,
            performanceCores: p,
            efficiencyCores: e,
            memoryBytes: memGB * 1_073_741_824,
            osVersion: "macOS 27.3.1",
            physicalCores: physicalCores
        )
    }
}