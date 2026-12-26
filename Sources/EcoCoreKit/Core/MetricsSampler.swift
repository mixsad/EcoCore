import Foundation

/// A complete system reading shown by the dashboard.
public struct SystemMetrics: Sendable, Equatable {
    public var timestamp: Date
    public var battery: BatterySnapshot
    public var memory: MemorySnapshot
    public var cores: [CoreSample]
    public var cpuOverall: Double
    /// Composite 0...1 gauge: mostly observed CPU load, partly run-queue pressure.
    public var cpuPressure: Double
    public var loadAverage: Double
    /// 0 nominal, 1 fair, 2 serious, 3 critical (ProcessInfo.ThermalState).
    public var thermalState: Int
    public var hardware: HardwareProfile

    public var chipName: String { hardware.chipName }
    public var pCoreCount: Int { hardware.performanceCores }
    public var eCoreCount: Int { hardware.efficiencyCores }

    public init(
        timestamp: Date = Date(),
        battery: BatterySnapshot,
        memory: MemorySnapshot,
        cores: [CoreSample],
        cpuOverall: Double,
        cpuPressure: Double,
        loadAverage: Double,
        thermalState: Int,
        hardware: HardwareProfile
    ) {
        self.timestamp = timestamp
        self.battery = battery
        self.memory = memory
        self.cores = cores
        self.cpuOverall = cpuOverall
        self.cpuPressure = cpuPressure
        self.loadAverage = loadAverage
        self.thermalState = thermalState
        self.hardware = hardware
    }
}

/// Collects battery, power, memory and per-core metrics without root privileges.
/// `sample()` is only ever called from one queue at a time (the dashboard sampler queue).
public final class MetricsSampler: @unchecked Sendable {
    public let topology: CoreTopology
    public let hardware: HardwareProfile
    private let cpuReader = CPULoadReader()

    public init(topology: CoreTopology = .current(), hardware: HardwareProfile? = nil) {
        self.topology = topology
        self.hardware = hardware ?? HardwareProfile.current(topology: topology)
    }

    public func sample() -> SystemMetrics {
        let now = Date()
        var battery = BatteryReader.read() ?? BatterySnapshot.unknown
        // Desktops (Mac mini / Studio / Pro / iMac) have no AppleSmartBattery; still read
        // whole-system power from AppleSMC when available so the power metric stays live.
        if battery.powerWatts == nil, let watts = BatteryReader.systemPowerWatts() {
            battery.powerWatts = watts
        }
        let memory = MemoryReader.read() ?? MemorySnapshot.zero
        let cpu = cpuReader.sample(topology: topology)
        let load = Sysctl.loadAverages().one
        let coreCount = Double(max(1, topology.totalCores))
        let loadNorm = min(1.0, max(0.0, load / coreCount))
        let pressure = min(1.0, max(cpu.overall, 0.65 * cpu.overall + 0.35 * loadNorm))

        var thermal = 0
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = 0
        case .fair: thermal = 1
        case .serious: thermal = 2
        case .critical: thermal = 3
        @unknown default: thermal = 0
        }

        return SystemMetrics(
            timestamp: now,
            battery: battery,
            memory: memory,
            cores: cpu.cores,
            cpuOverall: cpu.overall,
            cpuPressure: pressure,
            loadAverage: load,
            thermalState: thermal,
            hardware: hardware
        )
    }
}