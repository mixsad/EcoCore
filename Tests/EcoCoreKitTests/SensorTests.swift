import XCTest
import Darwin
@testable import EcoCoreKit

final class SensorTests: XCTestCase {
    func testTopologyIndicesPartitionAllCores() {
        let topology = CoreTopology.current()
        XCTAssertFalse(topology.chipName.isEmpty)
        XCTAssertGreaterThanOrEqual(topology.totalCores, 1)
        XCTAssertEqual(topology.performanceCores + topology.efficiencyCores, topology.totalCores)
        XCTAssertGreaterThanOrEqual(topology.physicalCores, 1)
        XCTAssertLessThanOrEqual(topology.physicalCores, topology.totalCores)
        XCTAssertEqual(topology.efficiencyIndices.count, topology.efficiencyCores)
        XCTAssertEqual(topology.performanceIndices.count, topology.performanceCores)

        let all = Set(topology.efficiencyIndices).union(topology.performanceIndices)
        XCTAssertEqual(all, Set(0..<topology.totalCores))
        XCTAssertTrue(Set(topology.efficiencyIndices).isDisjoint(with: Set(topology.performanceIndices)))

        if topology.efficiencyCores > 0 {
            // On Apple Silicon the E cluster is enumerated first in IODeviceTree:/cpus.
            XCTAssertEqual(topology.efficiencyIndices, Array(0..<topology.efficiencyCores))
        }
    }

    func testSplitPerfLevelsCoversAllClusterLayouts() {
        // Current Apple Silicon layouts: level 0 = performance, level 1 = efficiency.
        let layouts: [([Int], Int, Int, Int)] = [
            ([8, 2], 10, 8, 2),     // M1 Pro / M1 Max
            ([10, 4], 14, 10, 4),   // M2 Pro / M4 Pro
            ([12, 4], 16, 12, 4),   // M3 Max
            ([6, 6], 12, 6, 6),     // M3 Pro
            ([4, 4], 8, 4, 4),      // M2 / M3 base
            ([8, 4, 2], 14, 8, 6),  // future chips with a third efficiency level
            ([8], 8, 8, 0),         // symmetric CPU with a single perf level
            ([], 16, 16, 0)         // Intel / VM without perf levels
        ]
        for (levels, logical, perf, eff) in layouts {
            let split = CoreTopology.splitPerfLevels(levels, totalLogical: logical)
            XCTAssertEqual(split.performance, perf, "levels \(levels)")
            XCTAssertEqual(split.efficiency, eff, "levels \(levels)")
        }
    }

    func testLiveMemoryTotalMatchesInstalledMemory() {
        XCTAssertEqual(
            HardwareProfile.current().memoryBytes,
            ProcessInfo.processInfo.physicalMemory,
            "installed RAM must come from physicalMemory on every model"
        )
    }

    func testTopologyMatchesThisM1Pro() throws {
        guard ProcessInfo.processInfo.machineModelIdentifier == "MacBookPro18,3" || ProcessInfo.processInfo.machineModelIdentifier == "MacBookPro18,1" else {
            throw XCTSkip("Hardware-specific expectation only applies to 14/16-inch M1 Pro")
        }
        let topology = CoreTopology.current()
        XCTAssertEqual(topology.totalCores, 10)
        XCTAssertEqual(topology.performanceCores, 8)
        XCTAssertEqual(topology.efficiencyCores, 2)
        XCTAssertEqual(topology.efficiencyIndices, [0, 1])
    }

    func testMemoryReaderLiveValues() throws {
        let snapshot = try XCTUnwrap(MemoryReader.read())
        XCTAssertEqual(snapshot.totalBytes, ProcessInfo.processInfo.physicalMemory)
        XCTAssertGreaterThan(snapshot.totalBytes, 1_000_000_000)
        XCTAssertLessThanOrEqual(snapshot.usedBytes, snapshot.totalBytes)
        XCTAssertGreaterThan(snapshot.usedBytes, 0)
        XCTAssertTrue((0...1).contains(snapshot.pressure))
        XCTAssertTrue((1...4).contains(snapshot.pressureLevel))
        XCTAssertLessThanOrEqual(snapshot.appBytes + snapshot.wiredBytes + snapshot.compressedBytes, snapshot.totalBytes)
        if let free = snapshot.kernelFreePercent {
            XCTAssertTrue((0...100).contains(free))
        }
    }

    func testCPULoadReaderProducesPerCoreSamples() throws {
        let topology = CoreTopology.current()
        let reader = CPULoadReader()
        let first = reader.sample(topology: topology)
        XCTAssertEqual(first.cores.count, topology.totalCores)
        XCTAssertEqual(first.overall, 0, accuracy: 0.0001, "first sample has no delta window")

        usleep(80_000)
        let second = reader.sample(topology: topology)
        XCTAssertEqual(second.cores.count, topology.totalCores)
        XCTAssertTrue((0...1).contains(second.overall))
        let eSet = Set(topology.efficiencyIndices)
        for core in second.cores {
            XCTAssertTrue((0...1).contains(core.usage))
            XCTAssertEqual(core.isEfficiency, eSet.contains(core.index))
        }
    }

    func testMetricsSamplerProducesCoherentReading() {
        let sampler = MetricsSampler()
        _ = sampler.sample()
        usleep(60_000)
        let metrics = sampler.sample()
        XCTAssertEqual(metrics.cores.count, sampler.topology.totalCores)
        XCTAssertEqual(metrics.pCoreCount, sampler.topology.performanceCores)
        XCTAssertEqual(metrics.eCoreCount, sampler.topology.efficiencyCores)
        XCTAssertEqual(metrics.chipName, sampler.topology.chipName)
        XCTAssertTrue((0...1).contains(metrics.cpuPressure))
        XCTAssertTrue((0...1).contains(metrics.cpuOverall))
        XCTAssertGreaterThanOrEqual(metrics.loadAverage, 0)
        XCTAssertGreaterThan(metrics.memory.totalBytes, 0)
        XCTAssertTrue((0...100).contains(metrics.battery.percentage))
    }
}

private extension ProcessInfo {
    var machineModelIdentifier: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }
}