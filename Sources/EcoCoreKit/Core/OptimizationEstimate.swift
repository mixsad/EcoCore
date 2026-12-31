import Foundation

/// A deliberately conservative estimate of the power saved by the current EcoCore mode.
///
/// What is measured: per-core utilization from `host_processor_info`, the active mode, and the
/// live battery/discharge telemetry. What is modelled: how much power an active efficiency-core
/// equivalent would have used on a performance core on Apple Silicon. Display, GPU, Wi-Fi and the
/// extra benefit of frozen background apps are intentionally excluded, so the number is a lower
/// bound rather than a marketing figure.
public struct OptimizationEstimate: Sendable, Equatable {
    /// Estimated instantaneous power saved in watts (0 when off or not applicable).
    public var savedWatts: Double
    /// Estimated relative battery-life gain while discharging on battery (nil when unavailable).
    public var runtimeGainPercent: Double?
    /// Estimated extra minutes left on the current discharge estimate (nil when unavailable).
    public var runtimeGainMinutes: Int?
    /// Total busy efficiency-core equivalents currently measured (sum of per-core usage).
    public var efficiencyCoreLoad: Double
    /// Total busy performance-core equivalents currently measured.
    public var performanceCoreLoad: Double
    public var efficiencyCoreCount: Int
    public var performanceCoreCount: Int
    /// True when a mode is actively managing processes and the E-core estimate applies.
    public var isActive: Bool

    public init(
        savedWatts: Double,
        runtimeGainPercent: Double?,
        runtimeGainMinutes: Int?,
        efficiencyCoreLoad: Double,
        performanceCoreLoad: Double,
        efficiencyCoreCount: Int,
        performanceCoreCount: Int,
        isActive: Bool
    ) {
        self.savedWatts = savedWatts
        self.runtimeGainPercent = runtimeGainPercent
        self.runtimeGainMinutes = runtimeGainMinutes
        self.efficiencyCoreLoad = efficiencyCoreLoad
        self.performanceCoreLoad = performanceCoreLoad
        self.efficiencyCoreCount = efficiencyCoreCount
        self.performanceCoreCount = performanceCoreCount
        self.isActive = isActive
    }
}

public enum OptimizationEstimator {
    /// Conservative net saving of moving one fully busy efficiency-core equivalent off the P
    /// cluster on Apple Silicon (P active ≈ 1.4–1.8 W, E active ≈ 0.5–0.9 W; the lower end is used).
    public static let wattsSavedPerEfficiencyCoreEquivalent = 0.65

    public static func estimate(
        mode: EcoMode,
        hardware: HardwareProfile,
        cores: [CoreSample],
        battery: BatterySnapshot,
        status: EngineStatus
    ) -> OptimizationEstimate {
        let performance = cores.filter { !$0.isEfficiency }
        let efficiency = cores.filter { $0.isEfficiency }
        let pLoad = performance.reduce(0.0) { $0 + max(0, min(1, $1.usage)) }
        let eLoad = efficiency.reduce(0.0) { $0 + max(0, min(1, $1.usage)) }
        let eCount = hardware.efficiencyCores
        let pCount = hardware.performanceCores

        let active = mode != .off
            && status.mode == mode
            && eCount > 0
            && !status.isAudioGlobalPause
            && status.managedProcessCount > 0
        var savedWatts = 0.0
        if active {
            let usableE = min(eLoad, Double(eCount))
            savedWatts = usableE * wattsSavedPerEfficiencyCoreEquivalent
            if savedWatts < 0.02 { savedWatts = 0 }
        }

        var gainPercent: Double?
        var gainMinutes: Int?
        if savedWatts > 0,
           battery.isAvailable,
           !battery.isExternalPower,
           let power = battery.powerWatts, power > 0.5,
           let remaining = battery.remainingMinutes, remaining > 0 {
            // Never claim more than a third of the live draw; the model is conservative anyway.
            let boundedSaved = min(savedWatts, power * 0.35)
            let percent = boundedSaved / max(power - boundedSaved, 0.1) * 100
            gainPercent = percent
            gainMinutes = Int((Double(remaining) * percent / 100).rounded())
        }

        return OptimizationEstimate(
            savedWatts: savedWatts,
            runtimeGainPercent: gainPercent,
            runtimeGainMinutes: gainMinutes,
            efficiencyCoreLoad: eLoad,
            performanceCoreLoad: pLoad,
            efficiencyCoreCount: eCount,
            performanceCoreCount: pCount,
            isActive: active
        )
    }
}
