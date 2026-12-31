import Foundation

/// The same rolling window accepts panel and background power readings. This is a comparison,
/// not an attribution of changes in GPU, display or other system loads to this app.
struct PowerComparison: Equatable {
    static let window = 10
    static let quickInterval: TimeInterval = 2
    static let idleInterval: TimeInterval = 30
    private static let gapLimit: TimeInterval = 45
    private static let cacheLimit: TimeInterval = 90
    private var quickUntil = Date.distantPast

    /// Bound the initial burst even when the meter stalls or is unavailable.
    func interval(visible: Bool, at now: Date) -> TimeInterval {
        visible || now < quickUntil ? Self.quickInterval : Self.idleInterval
    }

    mutating func begin(mode: EcoMode, at now: Date) {
        resetSamples(mode: mode)
        cachedAge = 0
        quickUntil = now.addingTimeInterval(Self.quickInterval * Double(Self.window))
    }

    private(set) var samples: [Double] = []
    private(set) var baseline: Double?
    private var baselineDate: Date?
    private var lastSample: Date?
    private var lastPoll: Date?
    private var lastCounter: UInt64?
    private var lastCounterWatts: Double?
    private var counterChangedAt: Date?
    private var cachedAge: TimeInterval = 0
    private var source: PowerSource?
    private var mode: EcoMode = .off

    private struct PowerSource: Equatable {
        let meter: BatterySnapshot.Meter
        let external: Bool
        let charging: Bool
    }

    var waitingForUpdate: Bool { cachedAge >= 10 }

    var stale: Bool {
        (samples.count == Self.window && Set(samples).count < 3) || cachedAge > Self.cacheLimit
    }

    var average: Double? {
        guard Set(samples).count >= 3 else { return nil }
        return samples.reduce(0, +) / Double(samples.count)
    }

    /// Positive means higher draw. Report both directions without a positive-savings bias.
    var delta: Double? {
        guard mode != .off, let average, let baseline else { return nil }
        return average - baseline
    }

    private mutating func resetSamples(mode: EcoMode) {
        self.mode = mode
        samples.removeAll(keepingCapacity: true)
        lastSample = nil
        if mode == .off { baseline = nil; baselineDate = nil }
    }

    mutating func record(_ battery: BatterySnapshot, at now: Date, mode: EcoMode, status: EngineStatus) {
        let key = PowerSource(meter: battery.meter, external: battery.isExternalPower, charging: battery.isCharging)
        let gap = lastPoll.map { !(0...Self.gapLimit).contains(now.timeIntervalSince($0)) } ?? false
        lastPoll = now
        if source != key || gap {
            lastCounter = nil
            counterChangedAt = nil
            source = key
            baseline = nil
            baselineDate = nil
            begin(mode: mode, at: now)
        } else if self.mode != mode {
            begin(mode: mode, at: now)
        }
        if let date = baselineDate, !(0...300).contains(now.timeIntervalSince(date)) {
            baseline = nil
            baselineDate = nil
        }
        // Do not count cached reports twice or carry an Off reading into a new mode.
        let cached = battery.powerCounter != nil && battery.powerCounter == lastCounter
            && battery.powerWatts == lastCounterWatts
        let age = counterChangedAt.map { now.timeIntervalSince($0) } ?? 0
        cachedAge = cached ? age : 0
        guard let watts = battery.powerWatts, Self.canMeasure(battery, mode: mode, status: status),
              cachedAge <= Self.cacheLimit else { resetSamples(mode: mode); return }
        guard !cached else { return }
        if let lastSample, now.timeIntervalSince(lastSample) < 1.5 { return }
        if battery.powerCounter != nil, age > Self.cacheLimit {
            resetSamples(mode: mode)
        }
        lastCounter = battery.powerCounter
        lastCounterWatts = watts
        counterChangedAt = now
        lastSample = now
        samples.append(watts)
        if samples.count > Self.window { samples.removeFirst() }
        if mode == .off {
            baseline = average
            baselineDate = baseline == nil ? nil : now
        }
    }

    static func canMeasure(_ battery: BatterySnapshot, mode: EcoMode, status: EngineStatus) -> Bool {
        guard let watts = battery.powerWatts, watts.isFinite, watts > 0,
              battery.meter != .charge, status.mode == mode, status.lastRestoreClean,
              status.lastError == nil, !status.isAudioGlobalPause else { return false }
        return mode == .off || status.managedProcessCount > 0 || status.frozenGroupCount > 0 || status.isThrottling
    }
}
