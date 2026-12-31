import Foundation
import IOKit
import CProc

enum SMCPower {
    /// Whole-Mac power from the AppleSMC "PSTR" key, in watts.
    static func readWatts() -> Double? {
        var value = 0.0
        return ec_smc_read_float("PSTR", &value) == 0 ? value : nil
    }
}

/// A single reading of the internal battery and the system power telemetry.
public struct BatterySnapshot: Sendable, Equatable {
    /// Percentage shown in the menu bar (0...100, relative to full charge).
    public var percentage: Double
    /// Raw remaining charge in mAh.
    public var rawCurrentCapacity: Int
    /// Current full-charge capacity in mAh (degrades with age).
    public var fullChargeCapacity: Int
    /// Factory design capacity in mAh.
    public var designCapacity: Int
    /// fullChargeCapacity / designCapacity (0...1), nil when unavailable.
    public var health: Double?
    public var cycleCount: Int?
    public var isExternalPower: Bool
    public var isCharging: Bool
    public var isFullyCharged: Bool
    public var voltage: Double?
    public var amperage: Double?
    public enum Meter: Sendable {
        case system, adapter, discharge, charge
    }
    public var meter: Meter = .system
    /// IORegistry can return the same cached telemetry for several polls.
    var powerCounter: UInt64?
    /// Real-time system power in watts (battery draw on battery, adapter draw on AC).
    public var powerWatts: Double?
    /// System estimate of minutes left while on battery.
    public var remainingMinutes: Int?
    /// System estimate of minutes until full while charging.
    public var minutesToFull: Int?
    public var timestamp: Date

    /// False for the `.unknown` snapshot used on Macs without an accessible internal battery
    /// (Mac mini, Mac Studio, Mac Pro, iMac, and similar mains-powered models).
    public var isAvailable: Bool { timestamp != .distantPast }

    public init(
        percentage: Double,
        rawCurrentCapacity: Int,
        fullChargeCapacity: Int,
        designCapacity: Int,
        health: Double?,
        cycleCount: Int?,
        isExternalPower: Bool,
        isCharging: Bool,
        isFullyCharged: Bool,
        voltage: Double?,
        amperage: Double?,
        powerWatts: Double?,
        remainingMinutes: Int?,
        minutesToFull: Int?,
        timestamp: Date = Date()
    ) {
        self.percentage = percentage
        self.rawCurrentCapacity = rawCurrentCapacity
        self.fullChargeCapacity = fullChargeCapacity
        self.designCapacity = designCapacity
        self.health = health
        self.cycleCount = cycleCount
        self.isExternalPower = isExternalPower
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.voltage = voltage
        self.amperage = amperage
        self.powerWatts = powerWatts
        self.remainingMinutes = remainingMinutes
        self.minutesToFull = minutesToFull
        self.timestamp = timestamp
    }

    public static let unknown = BatterySnapshot(
        percentage: 0,
        rawCurrentCapacity: 0,
        fullChargeCapacity: 0,
        designCapacity: 0,
        health: nil,
        cycleCount: nil,
        isExternalPower: false,
        isCharging: false,
        isFullyCharged: false,
        voltage: nil,
        amperage: nil,
        powerWatts: nil,
        remainingMinutes: nil,
        minutesToFull: nil,
        timestamp: .distantPast
    )
}

/// Reads AppleSmartBattery via IOKit. No root privileges required.
public enum BatteryReader {
    public static func read(includeSystemPower: Bool = true) -> BatterySnapshot? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let cfProps = propsRef?.takeRetainedValue(),
              let props = cfProps as? [String: Any],
              var snapshot = parse(props)
        else { return nil }

        // Since macOS 27 the PowerTelemetryData counters can stay frozen for unentitled
        // processes, while the SMC key "PSTR" still reports whole-Mac power in real time
        // (float, watts) without root. Prefer it whenever it is available.
        if includeSystemPower, let smcWatts = SMCPower.readWatts() {
            snapshot.meter = .system
            snapshot.powerCounter = nil
            snapshot.powerWatts = smcWatts
        }
        return snapshot
    }

    /// Whole-system power in watts via AppleSMC `PSTR`, usable even on Macs without a battery.
    public static func systemPowerWatts() -> Double? {
        SMCPower.readWatts()
    }

    /// Parses the IORegistry properties dictionary. Exposed for unit tests.
    public static func parse(_ props: [String: Any], timestamp: Date = Date()) -> BatterySnapshot? {
        let batteryData = props["BatteryData"] as? [String: Any] ?? [:]
        let telemetry = props["PowerTelemetryData"] as? [String: Any] ?? [:]

        func number(_ dict: [String: Any], _ key: String) -> Double? {
            if let n = dict[key] as? NSNumber { return n.doubleValue }
            if let d = dict[key] as? Double { return d }
            if let i = dict[key] as? Int { return Double(i) }
            return nil
        }

        let external = (props["ExternalConnected"] as? NSNumber)?.boolValue ?? false
        let charging = (props["IsCharging"] as? NSNumber)?.boolValue ?? false
        let fullyCharged = (props["FullyCharged"] as? NSNumber)?.boolValue ?? false

        let rawCurrent = Int(number(batteryData, "AppleRawCurrentCapacity") ?? number(props, "AppleRawCurrentCapacity") ?? 0)
        let rawMax = Int(number(batteryData, "AppleRawMaxCapacity") ?? number(props, "AppleRawMaxCapacity") ?? number(batteryData, "FullChargeCapacity") ?? 0)
        let design = Int(number(batteryData, "DesignCapacity") ?? number(props, "DesignCapacity") ?? 0)

        var pct = number(props, "CurrentCapacity") ?? number(batteryData, "CurrentCapacity")
        if let p = pct, p > 100 {
            // Some battery firmwares report CurrentCapacity in mAh rather than percent;
            // prefer the raw capacity ratio, and only then fall back to the /100 heuristic.
            if rawMax > 0, rawCurrent > 0 {
                pct = Double(rawCurrent) / Double(rawMax) * 100
            } else {
                pct = p / 100.0
            }
        }
        if pct == nil, rawMax > 0 { pct = Double(rawCurrent) / Double(rawMax) * 100 }
        let percentage = min(100, max(0, pct ?? 0))
        let health: Double? = (design > 0 && rawMax > 0) ? Double(rawMax) / Double(design) : nil
        let cycleCount = number(props, "CycleCount").map { Int($0) }

        let voltage = number(props, "Voltage")
        let amperage = number(props, "Amperage") ?? number(props, "InstantAmperage")

        // Real power: PMU telemetry (mW) first, then V × I fallback.
        var meter = BatterySnapshot.Meter.system
        var watts: Double?
        let systemPowerIn = number(telemetry, "SystemPowerIn")
        let systemLoad = number(telemetry, "SystemLoad")
        let telemetryBatteryPower = number(telemetry, "BatteryPower")
        if external {
            if let v = systemPowerIn, v > 0 {
                meter = .adapter
                watts = v / 1000
            } else if let v = systemLoad, v > 0 {
                watts = v / 1000
            } else if charging, let v = voltage, let i = amperage, i != 0 {
                meter = .charge
                watts = abs(v * i) / 1_000_000
            }
        } else {
            if let v = telemetryBatteryPower, v != 0 {
                meter = .discharge
                watts = abs(v) / 1000
            } else if let v = voltage, let i = amperage, i != 0 {
                meter = .discharge
                watts = abs(v * i) / 1_000_000
            } else if let v = systemLoad, v > 0 {
                watts = v / 1000
            }
        }

        var remaining: Int?
        var minutesToFull: Int?
        let timeRemaining = number(props, "TimeRemaining")
            ?? number(props, "AvgTimeToEmpty")
            ?? number(batteryData, "AvgTimeToEmpty")
        if external {
            if charging {
                let fullTime = number(props, "AvgTimeToFull") ?? number(batteryData, "AvgTimeToFull")
                if let t = fullTime, t > 0, t < 65535 { minutesToFull = Int(t) }
            }
        } else if let t = timeRemaining, t > 0, t < 65535 {
            remaining = Int(t)
        } else if let w = watts, w > 0.2, let v = voltage, v > 0, rawCurrent > 0 {
            let wh = Double(rawCurrent) / 1000.0 * (v / 1000.0)
            remaining = max(1, Int((wh / w) * 60))
        }

        var result = BatterySnapshot(
            percentage: percentage,
            rawCurrentCapacity: rawCurrent,
            fullChargeCapacity: rawMax,
            designCapacity: design,
            health: health,
            cycleCount: cycleCount,
            isExternalPower: external,
            isCharging: charging,
            isFullyCharged: fullyCharged,
            voltage: voltage,
            amperage: amperage,
            powerWatts: watts,
            remainingMinutes: remaining,
            minutesToFull: minutesToFull,
            timestamp: timestamp
        )
        result.meter = meter
        let counterKey: String?
        switch meter {
        case .adapter: counterKey = "SystemPowerInAccumulatorCount"
        case .system: counterKey = "SystemLoadAccumulatorCount"
        case .discharge where telemetryBatteryPower != nil && telemetryBatteryPower != 0:
            counterKey = "BatteryPowerAccumulatorCount"
        default: counterKey = nil
        }
        if let counterKey, let count = telemetry[counterKey] as? NSNumber {
            result.powerCounter = count.uint64Value
        }
        return result
    }
}