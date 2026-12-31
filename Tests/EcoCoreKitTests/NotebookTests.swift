import XCTest
import SwiftUI
import ImageIO
@testable import EcoCoreKit

final class NotebookTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 500)

    private func collect(_ watts: Double, mode: EcoMode, offset: Int, into comparison: inout PowerComparison) {
        var battery = BatterySnapshot.unknown
        for n in 0..<PowerComparison.window {
            battery.powerWatts = watts + Double(2*n - 9) / 16
            comparison.record(battery, at: start.addingTimeInterval(Double(offset + n*2)), mode: mode,
                              status: EngineStatus(mode: mode, managedProcessCount: mode == .off ? 0 : 2))
        }
    }

    func testUnchangingTelemetryCannotBecomeABaseline() {
        var comparison = PowerComparison()
        var battery = BatterySnapshot.unknown
        for n in 0..<10 {
            battery.powerWatts = n < 8 ? 42.948 : 41.497
            comparison.record(battery, at: start.addingTimeInterval(Double(n*2)), mode: .off, status: .init())
        }
        XCTAssertTrue(comparison.stale)
        XCTAssertNil(comparison.average)
        XCTAssertNil(comparison.baseline)
        collect(9, mode: .off, offset: 20, into: &comparison)
        XCTAssertEqual(comparison.baseline, 9)
    }

    func testReportsBothDirectionsAndRequiresMatchedBaseline() {
        var comparison = PowerComparison()
        collect(8, mode: .efficiency, offset: 0, into: &comparison)
        XCTAssertNil(comparison.delta)
        collect(10, mode: .off, offset: 20, into: &comparison)
        collect(7, mode: .efficiency, offset: 40, into: &comparison)
        XCTAssertEqual(comparison.delta, -3)
        collect(11, mode: .extreme, offset: 60, into: &comparison)
        XCTAssertEqual(comparison.delta, 1)
        collect(7, mode: .efficiency, offset: 400, into: &comparison)
        XCTAssertNil(comparison.delta)
    }

    func testMeterSwitchesDropBaselineAndInvalidOrPausedSamplesAreNeverZeroFilled() {
        var comparison = PowerComparison()
        collect(10, mode: .off, offset: 0, into: &comparison)
        var battery = BatterySnapshot.unknown
        battery.meter = .adapter
        battery.powerWatts = 6
        let active = EngineStatus(mode: .efficiency, managedProcessCount: 2)
        comparison.record(battery, at: start.addingTimeInterval(20), mode: .efficiency, status: active)
        XCTAssertNil(comparison.baseline)
        XCTAssertNil(comparison.average)
        XCTAssertEqual(comparison.samples, [6])
        var paused = active
        paused.isAudioGlobalPause = true
        comparison.record(battery, at: start.addingTimeInterval(22), mode: .efficiency, status: paused)
        XCTAssertTrue(comparison.samples.isEmpty)
        for invalid in [nil, Double.nan, 0, -8, .infinity] {
            battery.powerWatts = invalid
            comparison.record(battery, at: start.addingTimeInterval(24), mode: .efficiency, status: active)
            XCTAssertTrue(comparison.samples.isEmpty)
        }
    }

    func testCachedTelemetryCountsOnceEvenAcrossModeChanges() throws {
        var comparison = PowerComparison()
        func report(_ second: Int, _ counter: Int, _ watts: Int, _ mode: EcoMode = .off) throws {
            let battery = try XCTUnwrap(BatteryReader.parse([
                "ExternalConnected": true,
                "PowerTelemetryData": ["SystemPowerIn": watts * 1000, "SystemPowerInAccumulatorCount": counter]
            ]))
            XCTAssertEqual(battery.powerCounter, UInt64(counter))
            comparison.record(battery, at: start.addingTimeInterval(Double(second)), mode: mode,
                              status: EngineStatus(mode: mode, managedProcessCount: 2))
        }
        try report(0, 1, 10)
        try report(20, 1, 10)
        XCTAssertTrue(comparison.waitingForUpdate)
        XCTAssertEqual(comparison.samples, [10])
        try report(50, 2, 9)
        try report(80, 2, 9)
        try report(110, 3, 11)
        XCTAssertEqual(comparison.baseline, 10)
        try report(112, 3, 11, .efficiency)
        XCTAssertTrue(comparison.samples.isEmpty)
        for second in [140, 170, 200, 230] { try report(second, 4, 7, .efficiency) }
        XCTAssertEqual(comparison.samples, [7])
        try report(260, 4, 7, .efficiency)
        XCTAssertTrue(comparison.stale)
        XCTAssertNil(comparison.average)
        try report(290, 5, 8, .efficiency)
        XCTAssertFalse(comparison.stale)
        XCTAssertEqual(comparison.samples, [8])
    }

    @MainActor
    func testClosingAndReopeningPreservesBackgroundReadings() {
        let hardware = HardwareProfile.makeForTesting(chip: "Apple M1 Pro", p: 8, e: 2, memGB: 32)
        let metrics = SystemMetrics(battery: .unknown, memory: .zero, cores: [], cpuOverall: 0,
                                    cpuPressure: 0, loadAverage: 0, thermalState: 0, hardware: hardware)
        var comparison = PowerComparison()
        collect(10, mode: .off, offset: 0, into: &comparison)
        let active = EngineStatus(mode: .efficiency, managedProcessCount: 1)
        comparison.begin(mode: .efficiency, at: start.addingTimeInterval(20))
        let model = DashboardModel(metrics: metrics, status: active, comparison: comparison,
                                   cpuHistory: [], memoryHistory: [])
        model.panelVisibilityChanged(true)
        model.panelVisibilityChanged(false)
        for (offset, watts) in [(22, 6.0), (24, 7.0), (26, 8.0)] {
            var battery = BatterySnapshot.unknown
            battery.powerWatts = watts
            model.recordPower(battery, at: start.addingTimeInterval(Double(offset)), status: active)
        }
        XCTAssertFalse(model.panelVisible)
        XCTAssertTrue(model.powerHistory.isEmpty)
        XCTAssertEqual(model.comparison.average, 7)
        XCTAssertEqual(model.comparison.delta, -3)
        for _ in 0..<3 {
            model.panelVisibilityChanged(true)
            XCTAssertEqual(model.powerHistory, [6,7,8])
            XCTAssertEqual(model.metrics.battery.powerWatts, 8)
            XCTAssertEqual(model.comparison.delta, -3)
            model.panelVisibilityChanged(false)
        }
    }

    func testSamplingSlowsWhenHiddenAndRecoversAfterSleep() {
        var comparison = PowerComparison()
        collect(10, mode: .off, offset: 0, into: &comparison)
        XCTAssertEqual(comparison.interval(visible: false, at: start.addingTimeInterval(18)), 2)
        XCTAssertEqual(comparison.interval(visible: false, at: start.addingTimeInterval(21)), 30)
        XCTAssertEqual(comparison.interval(visible: true, at: start.addingTimeInterval(21)), 2)
        var battery = BatterySnapshot.unknown
        battery.powerWatts = 8
        comparison.record(battery, at: start.addingTimeInterval(53), mode: .off, status: .init())
        XCTAssertEqual(comparison.samples.count, 10)
        XCTAssertNotNil(comparison.average)
        comparison.record(battery, at: start.addingTimeInterval(54), mode: .off, status: .init())
        XCTAssertEqual(comparison.samples.filter { $0 == 8 }.count, 1)
        let wake = start.addingTimeInterval(110)
        comparison.record(battery, at: wake, mode: .off, status: .init())
        XCTAssertEqual(comparison.samples, [8])
        XCTAssertNil(comparison.baseline)
        XCTAssertEqual(comparison.interval(visible: false, at: wake), 2)
    }

    func testBaselineExpiresDuringContinuousBackgroundSampling() {
        var comparison = PowerComparison()
        collect(10, mode: .off, offset: 0, into: &comparison)
        collect(7, mode: .extreme, offset: 20, into: &comparison)
        let active = EngineStatus(mode: .extreme, managedProcessCount: 1)
        for step in 1...10 {
            var battery = BatterySnapshot.unknown
            battery.powerWatts = 6 + Double(step % 3)
            comparison.record(battery, at: start.addingTimeInterval(Double(38 + step * 30)),
                              mode: .extreme, status: active)
            XCTAssertNotNil(comparison.average)
            XCTAssertEqual(comparison.delta != nil, step < 10)
        }
    }

    @MainActor
    func testDistinctAnimatedScenes() throws {
        var poses = Set<Data>()
        for mode in EcoMode.allCases {
            func frame(_ time: Double) throws -> Data {
                let renderer = ImageRenderer(content: CatScene(mode: mode, time: time).frame(width: 164, height: 60))
                let image = try XCTUnwrap(renderer.cgImage)
                return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            }
            let pose = try frame(0)
            XCTAssertNotEqual(pose, try frame(0.5))
            poses.insert(pose)
        }
        XCTAssertEqual(poses.count, EcoMode.allCases.count)
        guard let path = ProcessInfo.processInfo.environment["ECOCORE_PREVIEW_DIR"] else { return }
        let url = URL(fileURLWithPath: path).appendingPathComponent("notebook-modes.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 36, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary:
            [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var battery = BatterySnapshot.unknown
        battery.timestamp = start
        battery.percentage = 76
        for index in 0..<36 {
            let content = HStack(spacing: 22) {
                ForEach(EcoMode.allCases) { mode in
                    VStack(spacing: 7) {
                        BatterySketch(battery: battery, mode: mode, visible: false, stillTime: Double(index)/6)
                        Text(mode.shortTitle).font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(EcoTheme.tint(for: mode))
                    }
                }
            }.foregroundStyle(EcoTheme.ink).padding(18).background(EcoBackdrop()).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1.5
            let image = try XCTUnwrap(renderer.cgImage)
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary:
                [kCGImagePropertyGIFDelayTime: 1.0 / 6]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    @MainActor
    func testNotebookLayout() throws {
        let hardware = HardwareProfile.makeForTesting(chip: "Apple M1 Pro", p: 8, e: 2, memGB: 32)
        let loads = [0.6,0.82,0.33,0.15,0.12,0.25,0.02,0.03,0.17,0.14]
        let cores = loads.enumerated().map { CoreSample(index: $0.offset, isEfficiency: $0.offset < 2, usage: $0.element) }
        var memory = MemorySnapshot.zero
        memory.totalBytes = 32 << 30
        memory.usedBytes = 14_200_000_000
        var battery = BatterySnapshot.unknown
        battery.timestamp = start
        battery.percentage = 76
        battery.health = 0.92
        battery.cycleCount = 162
        battery.remainingMinutes = 385
        battery.powerWatts = 8.1
        let metrics = SystemMetrics(battery: battery, memory: memory, cores: cores, cpuOverall: 0.24,
                                    cpuPressure: 0.27, loadAverage: 2.1, thermalState: 0, hardware: hardware)
        for mode in EcoMode.allCases {
            let status = EngineStatus(mode: mode, managedProcessCount: mode == .off ? 0 : 42,
                                      frozenGroupCount: mode == .extreme ? 6 : 0)
            var comparison = PowerComparison()
            collect(10.4, mode: .off, offset: 0, into: &comparison)
            for (i, watts) in [6.6,7.8,8.1,9.9,6.2,8.1,6.9,11.0,8.9,8.1].enumerated() {
                var sample = battery
                sample.powerWatts = watts
                comparison.record(sample, at: start.addingTimeInterval(Double(20 + i*2)), mode: mode, status: status)
            }
            let model = DashboardModel(
                metrics: metrics, status: status, comparison: comparison,
                cpuHistory: [0.15,0.55,0.8,0.36,0.29,0.48,0.11,0.33,0.38,0.27],
                memoryHistory: [0.34,0.32,0.39,0.42,0.40,0.41,0.44,0.48,0.45,0.41]
            )
            let dark = mode == .extreme
            let renderer = ImageRenderer(content: DashboardView(model: model).environment(\.colorScheme, dark ? .dark : .light))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.width, 828)
            XCTAssertTrue((840...1250).contains(image.height))
            if let path = ProcessInfo.processInfo.environment["ECOCORE_PREVIEW_DIR"] {
                let url = URL(fileURLWithPath: path).appendingPathComponent("notebook-\(mode.rawValue).png")
                let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: url)
            }
        }
    }
}
