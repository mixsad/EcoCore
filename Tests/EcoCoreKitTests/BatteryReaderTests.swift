import XCTest
@testable import EcoCoreKit

final class BatteryReaderTests: XCTestCase {
    /// Values mirror a real AppleSmartBattery dump from an M1 Pro (macOS 27.3.1) on AC power.
    private let acFixture: [String: Any] = [
        "ExternalConnected": NSNumber(value: true),
        "IsCharging": NSNumber(value: false),
        "FullyCharged": NSNumber(value: true),
        "CycleCount": NSNumber(value: 638),
        "Voltage": NSNumber(value: 12551),
        "Amperage": NSNumber(value: 0),
        "CurrentCapacity": NSNumber(value: 100),
        "TimeRemaining": NSNumber(value: 65535),
        "AvgTimeToFull": NSNumber(value: 65535),
        "BatteryData": [
            "AppleRawCurrentCapacity": NSNumber(value: 4720),
            "AppleRawMaxCapacity": NSNumber(value: 4720),
            "DesignCapacity": NSNumber(value: 6075),
            "AvgTimeToEmpty": NSNumber(value: 65535)
        ] as [String: Any],
        "PowerTelemetryData": [
            "SystemPowerIn": NSNumber(value: 27927),
            "SystemLoad": NSNumber(value: 13000),
            "BatteryPower": NSNumber(value: 0)
        ] as [String: Any]
    ]

    private let dischargeFixture: [String: Any] = [
        "ExternalConnected": NSNumber(value: false),
        "IsCharging": NSNumber(value: false),
        "FullyCharged": NSNumber(value: false),
        "CycleCount": NSNumber(value: 638),
        "Voltage": NSNumber(value: 11500),
        "Amperage": NSNumber(value: -850),
        "CurrentCapacity": NSNumber(value: 71),
        "TimeRemaining": NSNumber(value: 180),
        "BatteryData": [
            "AppleRawCurrentCapacity": NSNumber(value: 3350),
            "AppleRawMaxCapacity": NSNumber(value: 4720),
            "DesignCapacity": NSNumber(value: 6075)
        ] as [String: Any],
        "PowerTelemetryData": [
            "BatteryPower": NSNumber(value: -9500)
        ] as [String: Any]
    ]

    func testACPowerFixture() throws {
        let snapshot = try XCTUnwrap(BatteryReader.parse(acFixture))
        XCTAssertEqual(snapshot.percentage, 100, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snapshot.health), 4720.0 / 6075.0, accuracy: 0.001)
        XCTAssertEqual(snapshot.cycleCount, 638)
        XCTAssertTrue(snapshot.isExternalPower)
        XCTAssertFalse(snapshot.isCharging)
        XCTAssertTrue(snapshot.isFullyCharged)
        XCTAssertEqual(try XCTUnwrap(snapshot.powerWatts), 27.927, accuracy: 0.001)
        // 65535 is the "unknown" sentinel and must never leak into the UI.
        XCTAssertNil(snapshot.remainingMinutes)
        XCTAssertNil(snapshot.minutesToFull)
        XCTAssertEqual(snapshot.designCapacity, 6075)
        XCTAssertEqual(snapshot.fullChargeCapacity, 4720)
    }

    func testDischargeFixture() throws {
        let snapshot = try XCTUnwrap(BatteryReader.parse(dischargeFixture))
        XCTAssertEqual(snapshot.percentage, 71, accuracy: 0.001)
        XCTAssertFalse(snapshot.isExternalPower)
        XCTAssertEqual(try XCTUnwrap(snapshot.powerWatts), 9.5, accuracy: 0.001)
        XCTAssertEqual(snapshot.remainingMinutes, 180)
        XCTAssertNil(snapshot.minutesToFull)
    }

    func testSentinelTimeFallsBackToCapacityEstimate() throws {
        var props = dischargeFixture
        props["TimeRemaining"] = NSNumber(value: 65535)
        let snapshot = try XCTUnwrap(BatteryReader.parse(props))
        // 3350 mAh * 11.5 V = 38.525 Wh; at 9.5 W that is ~243 minutes.
        XCTAssertEqual(try XCTUnwrap(snapshot.remainingMinutes), 243, accuracy: 2)
    }

    func testChargingFixture() throws {
        var props = acFixture
        props["IsCharging"] = NSNumber(value: true)
        props["FullyCharged"] = NSNumber(value: false)
        props["AvgTimeToFull"] = NSNumber(value: 90)
        props["CurrentCapacity"] = NSNumber(value: 64)
        let snapshot = try XCTUnwrap(BatteryReader.parse(props))
        XCTAssertTrue(snapshot.isCharging)
        XCTAssertEqual(snapshot.minutesToFull, 90)
        XCTAssertNil(snapshot.remainingMinutes)
        XCTAssertEqual(snapshot.percentage, 64, accuracy: 0.001)
    }

    func testRawCapacityFirmwareFallsBackToRawRatio() throws {
        var props = dischargeFixture
        // Some firmwares report CurrentCapacity in mAh instead of percent.
        props["CurrentCapacity"] = NSNumber(value: 3350)
        let snapshot = try XCTUnwrap(BatteryReader.parse(props))
        XCTAssertEqual(snapshot.percentage, 71, accuracy: 0.1)
    }

    func testBatteryAvailabilityFlag() throws {
        XCTAssertFalse(BatterySnapshot.unknown.isAvailable, "desktops have no internal battery")
        let snapshot = try XCTUnwrap(BatteryReader.parse(dischargeFixture))
        XCTAssertTrue(snapshot.isAvailable)
    }

    func testLiveBatteryReadIsSane() throws {
        guard let snapshot = BatteryReader.read() else {
            throw XCTSkip("No AppleSmartBattery on this host")
        }
        XCTAssertTrue((0...100).contains(snapshot.percentage))
        XCTAssertGreaterThan(snapshot.fullChargeCapacity, 0)
        if let health = snapshot.health {
            XCTAssertTrue((0.3...1.05).contains(health), "unexpected health \(health)")
        }
        if let power = snapshot.powerWatts {
            XCTAssertGreaterThanOrEqual(power, 0)
            XCTAssertLessThan(power, 200)
        }
        if let remaining = snapshot.remainingMinutes {
            XCTAssertGreaterThan(remaining, 0)
            XCTAssertLessThan(remaining, 65535)
        }
    }
}