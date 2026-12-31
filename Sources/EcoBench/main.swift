import Foundation
import Darwin
import EcoCoreKit
import CProc

// eco-bench: controlled power benchmark for EcoCore's two operating modes.
//
// It spawns a fixed set of CPU-bound child processes (10 on this Mac: 4 in one "foreground app"
// group and 6 in one "background app" group), applies the real EcoCore engine to those children
// only (never to the rest of the system), and alternates between:
//   default    — children at normal priority, macOS default scheduling
//   efficiency — children at PRIO_DARWIN_BG (efficiency cores), everything else untouched
//   extreme    — children clamped to efficiency cores; background group frozen with the heartbeat
//                pulse; front group throttled by the one-core token bucket
//
// Whole-system power (BatteryReader / PowerTelemetryData.SystemPowerIn on AC) is sampled at 2 Hz.
// Before every workload segment a baseline segment of the same machine with no benchmark workers
// is measured, so interleaved baselines absorb drift in whatever else is running on the Mac.

struct Options {
    var backgroundWorkers = 6
    var frontWorkers = 4
    var cycles = 3
    var baselineSeconds = 4.0
    var warmupSeconds = 2.0
    var measureSeconds = 7.0
    var sampleInterval = 0.5
    var output = "docs/audit-bench.json"

    static func parse() -> Options {
        var options = Options()
        var args = Array(CommandLine.arguments.dropFirst())
        func value() -> String? {
            guard !args.isEmpty else { return nil }
            return args.removeFirst()
        }
        while !args.isEmpty {
            let flag = args.removeFirst()
            switch flag {
            case "--bg": if let v = value(), let n = Int(v) { options.backgroundWorkers = max(0, n) }
            case "--fg": if let v = value(), let n = Int(v) { options.frontWorkers = max(1, n) }
            case "--cycles": if let v = value(), let n = Int(v) { options.cycles = max(1, n) }
            case "--baseline": if let v = value(), let n = Double(v) { options.baselineSeconds = max(1, n) }
            case "--warmup": if let v = value(), let n = Double(v) { options.warmupSeconds = max(0.5, n) }
            case "--measure": if let v = value(), let n = Double(v) { options.measureSeconds = max(2, n) }
            case "--out": if let v = value() { options.output = v }
            default: break
            }
        }
        return options
    }
}

enum BenchMode: String, Codable, CaseIterable {
    case `default` = "default"
    case efficiency = "efficiency"
    case extreme = "extreme"

    var ecoMode: EcoMode? {
        switch self {
        case .default: return nil
        case .efficiency: return .efficiency
        case .extreme: return .extreme
        }
    }

    var label: String {
        switch self {
        case .default: return "系统默认"
        case .efficiency: return "能效核心"
        case .extreme: return "极致单核"
        }
    }
}

struct BaselineSegment: Codable {
    var cycle: Int
    var beforeMode: BenchMode
    var samplesW: [Double]
    var medianW: Double
    var durationSeconds: Double
}

struct WorkloadSegment: Codable {
    var cycle: Int
    var mode: BenchMode
    var baselineMedianW: Double
    var samplesW: [Double]
    var powerMedianW: Double
    var powerMeanW: Double
    var powerMinW: Double
    var powerMaxW: Double
    var deltaOverBaselineW: Double
    var durationSeconds: Double
    var workerCPUSeconds: Double
    var workerCoreEquivalents: Double
    var eClusterBusy: Double
    var pClusterBusy: Double
    var cpuBusy: Double
    var memoryUsedGB: Double
    var managedProcessCount: Int
    var frozenGroupCount: Int
    var restoreClean: Bool
    var residualProcessCount: Int
    var prioritiesAfterOff: [Int32]
}

struct ModeSummary: Codable {
    var mode: BenchMode
    var label: String
    var cycleMediansW: [Double]
    var powerMedianW: Double
    var powerMeanW: Double
    var powerP25W: Double
    var powerP75W: Double
    var deltaOverBaselineW: Double
    var deltaOverBaselinePercent: Double
    var workerCoreEquivalents: Double
    var eClusterBusy: Double
    var pClusterBusy: Double
    var runtimeHoursAtFullCharge: Double
    var runtimeGainHoursVsDefault: Double
    var runtimeGainPercentVsDefault: Double
    var runtimeGainMinutesVsDefault: Double
}

struct BatteryMeta: Codable {
    var percentage: Double
    var rawCurrentCapacity: Int
    var fullChargeCapacity: Int
    var designCapacity: Int
    var voltageV: Double?
    var health: Double?
    var cycleCount: Int?
    var isExternalPower: Bool
    var usableEnergyWh: Double
    var designEnergyWh: Double?
    var powerWatts: Double?
}

struct HardwareMeta: Codable {
    var chipName: String
    var family: String
    var tier: ChipTier
    var performanceCores: Int
    var efficiencyCores: Int
    var memoryGB: Int
    var osVersion: String
    var strategyName: String
    var strategy: StrategyProfile
}

struct Summary: Codable {
    var usableEnergyWh: Double
    var baselineMedianW: Double
    var modes: [ModeSummary]
    var extremeVsEfficiencyGainHours: Double
    var extremeVsEfficiencyGainPercent: Double
    var extremeVsEfficiencyGainMinutes: Double
}

struct Report: Codable {
    var tool: String
    var timestamp: String
    var hostname: String
    var hardware: HardwareMeta
    var battery: BatteryMeta
    var methodology: [String: String]
    var options: [String: Int]
    var baselines: [BaselineSegment]
    var segments: [WorkloadSegment]
    var summary: Summary
}

struct Workers {
    var background: [Process]
    var front: [Process]
    var all: [Process] { background + front }
    var backgroundPids: [pid_t] { background.map(\.processIdentifier) }
    var frontPids: [pid_t] { front.map(\.processIdentifier) }
    var allPids: [pid_t] { backgroundPids + frontPids }
}

func spawnYes() throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
    process.arguments = []
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return process
}

func spawnWorkers(options: Options) throws -> Workers {
    let bg = try (0..<options.backgroundWorkers).map { _ in try spawnYes() }
    let fg = try (0..<options.frontWorkers).map { _ in try spawnYes() }
    return Workers(background: bg, front: fg)
}

func killWorkers(_ workers: Workers) {
    for process in workers.all where process.isRunning {
        let pid = process.processIdentifier
        kill(pid, SIGCONT)
        kill(pid, SIGKILL)
    }
    for process in workers.all where process.isRunning {
        process.waitUntilExit()
    }
}

func workerCPUNanoseconds(_ pids: [pid_t]) -> UInt64 {
    var total: UInt64 = 0
    for pid in pids {
        var value: UInt64 = 0
        if ec_task_cpu_time(pid, &value) == 0 {
            total &+= value
        }
    }
    return total
}

func readPowerSamples(seconds: Double, interval: Double) -> (samples: [Double], elapsed: Double) {
    let start = Date()
    var samples: [Double] = []
    let deadline = start.addingTimeInterval(seconds)
    while Date() < deadline {
        if let watts = BatteryReader.read()?.powerWatts, watts > 0 {
            samples.append(watts)
        }
        Thread.sleep(forTimeInterval: interval)
    }
    return (samples, Date().timeIntervalSince(start))
}

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let n = sorted.count
    if n % 2 == 1 { return sorted[n / 2] }
    return (sorted[n / 2 - 1] + sorted[n / 2]) / 2
}

func mean(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    return values.reduce(0, +) / Double(values.count)
}

func quantile(_ values: [Double], _ q: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let position = q * Double(sorted.count - 1)
    let low = Int(position.rounded(.down))
    let high = Int(position.rounded(.up))
    if low == high { return sorted[low] }
    let fraction = position - Double(low)
    return sorted[low] * (1 - fraction) + sorted[high] * fraction
}

func codeSign(_ value: Double, _ digits: Int = 2) -> Double {
    let factor = pow(10.0, Double(digits))
    return (value * factor).rounded() / factor
}

func makeEntry(pid: pid_t, bundlePath: String, name: String) -> ProcessEntry {
    ProcessEntry(
        pid: pid,
        ppid: getppid(),
        uid: getuid(),
        path: "\(bundlePath)/Contents/MacOS/\(name)",
        name: name,
        bundlePath: bundlePath,
        bundleIdentifier: "app.ecocore.bench.\(name.lowercased())",
        displayName: name,
        isSystemPath: false,
        isProtected: false
    )
}

func makeRuntime(workers: Workers) -> EngineRuntime {
    let frontPath = "/Applications/EcoBenchFront.app"
    let backgroundPath = "/Applications/EcoBenchBackground.app"
    let frontPids = workers.frontPids
    let backgroundPids = workers.backgroundPids
    var entries = frontPids.map { makeEntry(pid: $0, bundlePath: frontPath, name: "BenchFront") }
    entries += backgroundPids.map { makeEntry(pid: $0, bundlePath: backgroundPath, name: "BenchBackground") }
    let groups = [
        AppGroup(
            id: frontPath,
            bundlePath: frontPath,
            bundleIdentifier: "app.ecocore.bench.benchfront",
            displayName: "BenchFront",
            pids: frontPids
        ),
        AppGroup(
            id: backgroundPath,
            bundlePath: backgroundPath,
            bundleIdentifier: "app.ecocore.bench.benchbackground",
            displayName: "BenchBackground",
            pids: backgroundPids
        )
    ]
    let front = FrontmostApp(bundlePath: frontPath, pid: frontPids[0], name: "BenchFront")
    let uid = getuid()
    return EngineRuntime(
        scan: { entries.filter { $0.uid == uid } },
        makeGroups: { _ in groups.filter { !$0.pids.isEmpty } },
        frontmost: { front },
        audioActive: { false },
        setBackground: { pid, background in
            let who = id_t(UInt32(bitPattern: pid))
            return setpriority(PRIO_DARWIN_PROCESS, who, background ? PRIO_DARWIN_BG : 0) == 0
        },
        signal: { pid, sig in _ = kill(pid, sig) },
        alive: { pid in kill(pid, 0) == 0 },
        cpuTimeNs: { pid in
            var value: UInt64 = 0
            return ec_task_cpu_time(pid, &value) == 0 ? value : nil
        },
        monotonicMs: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 },
        priority: { pid in
            var value: Int32 = 0
            return ec_pid_priority(pid, &value) == 0 ? value : nil
        },
        audioActivePids: { [] }
    )
}

func readPriority(_ pid: pid_t) -> Int32? {
    var value: Int32 = 0
    return ec_pid_priority(pid, &value) == 0 ? value : nil
}

let options = Options.parse()
let topology = CoreTopology.current()
let hardware = HardwareProfile.current(topology: topology)
let strategy = hardware.strategy
let battery = BatteryReader.read()

guard let initialBattery = battery, initialBattery.powerWatts != nil || initialBattery.voltage != nil else {
    fputs("error: unable to read AppleSmartBattery telemetry\n", stderr)
    exit(1)
}

let usableEnergyWh = Double(initialBattery.fullChargeCapacity) / 1000.0 * (initialBattery.voltage ?? 0) / 1000.0
let designEnergyWh: Double? = {
    guard let v = initialBattery.voltage, initialBattery.designCapacity > 0 else { return nil }
    return Double(initialBattery.designCapacity) / 1000.0 * v / 1000.0
}()
guard usableEnergyWh > 5 else {
    fputs("error: battery capacity/voltage telemetry is missing\n", stderr)
    exit(1)
}

print("EcoCore audit benchmark")
print("  chip: \(hardware.chipName) · \(hardware.coreSummary) · \(hardware.memorySummary) · \(hardware.osVersion)")
print("  strategy: \(strategy.name) (scan \(strategy.scanInterval)s, heartbeat \(strategy.heartbeatPeriod)s / \(strategy.heartbeatPulse)s)")
print(String(format: "  battery: %.0f%% · full charge %.0f mAh @ %.2f V = %.2f Wh usable (design %.2f Wh, health %.1f%%)",
             initialBattery.percentage, Double(initialBattery.fullChargeCapacity), (initialBattery.voltage ?? 0) / 1000.0,
             usableEnergyWh, designEnergyWh ?? 0, (initialBattery.health ?? 0) * 100))
print(String(format: "  power source: %@ · current whole-system %.1f W",
             initialBattery.isExternalPower ? "AC" : "Battery", initialBattery.powerWatts ?? 0))
print("  workers: \(options.frontWorkers) foreground + \(options.backgroundWorkers) background CPU burners")
print("  protocol: baseline \(options.baselineSeconds)s → warmup \(options.warmupSeconds)s → measure \(options.measureSeconds)s, \(options.cycles) interleaved cycles")
print("")

var baselines: [BaselineSegment] = []
var segments: [WorkloadSegment] = []

let orders: [[BenchMode]] = [
    [.default, .efficiency, .extreme],
    [.extreme, .efficiency, .default],
    [.default, .efficiency, .extreme]
]

for cycle in 0..<options.cycles {
    let order = orders[cycle % orders.count]
    for mode in order {
        // 1. Interleaved baseline: same machine, no benchmark workers.
        let base = readPowerSamples(seconds: options.baselineSeconds, interval: options.sampleInterval)
        guard base.samples.count >= 2, Set(base.samples).count >= 2 else {
            fputs("error: missing or stale baseline power readings. No report generated.\n", stderr)
            exit(3)
        }
        let baselineMedian = median(base.samples)
        let baselineSegment = BaselineSegment(
            cycle: cycle,
            beforeMode: mode,
            samplesW: base.samples.map { codeSign($0) },
            medianW: codeSign(baselineMedian),
            durationSeconds: codeSign(base.elapsed, 2)
        )
        baselines.append(baselineSegment)

        // 2. Workload segment.
        let workers = try spawnWorkers(options: options)
        defer { killWorkers(workers) }

        let originalPriorities = workers.allPids.map { readPriority($0) ?? -1 }
        var controller: ModeController?
        if let ecoMode = mode.ecoMode {
            let c = ModeController(
                runtime: makeRuntime(workers: workers),
                config: EcoConfig(),
                tickInterval: 0.1,
                strategy: strategy
            )
            controller = c
            c.setMode(ecoMode)
            let deadline = Date().addingTimeInterval(4.0)
            while Date() < deadline {
                let status = c.status
                if status.mode == ecoMode && (status.managedProcessCount == workers.all.count || status.failedDemotionCount > 0) { break }
                Thread.sleep(forTimeInterval: 0.03)
            }
            let applied = c.status
            if applied.mode != ecoMode || applied.managedProcessCount != workers.all.count {
                fputs("error: mode \(mode.rawValue) could not manage every worker\n", stderr)
                c.shutdown()
                killWorkers(workers)
                exit(2)
            }
        }

        // Let the scheduler and power management settle before measuring.
        Thread.sleep(forTimeInterval: options.warmupSeconds)

        let cpuReader = CPULoadReader()
        _ = cpuReader.sample(topology: topology) // prime the counters
        let sampler = MetricsSampler(topology: topology, hardware: hardware)
        _ = sampler.sample()

        let cpuBefore = workerCPUNanoseconds(workers.allPids)
        let start = Date()
        var samples: [Double] = []
        let deadline = start.addingTimeInterval(options.measureSeconds)
        var statusMid = controller?.status
        while Date() < deadline {
            if let watts = BatteryReader.read()?.powerWatts, watts > 0 {
                samples.append(watts)
            }
            if statusMid == nil, let c = controller { statusMid = c.status }
            Thread.sleep(forTimeInterval: options.sampleInterval)
        }
        let elapsed = Date().timeIntervalSince(start)
        let cpuAfter = workerCPUNanoseconds(workers.allPids)
        let cpuSample = cpuReader.sample(topology: topology)
        let memory = sampler.sample().memory

        let engineStatus = controller?.status ?? statusMid
        let workerCPUSeconds = Double(cpuAfter &- cpuBefore) / 1_000_000_000.0
        let eCores = cpuSample.cores.filter(\.isEfficiency)
        let pCores = cpuSample.cores.filter { !$0.isEfficiency }
        let eBusy = eCores.isEmpty ? 0 : eCores.map(\.usage).reduce(0, +) / Double(eCores.count)
        let pBusy = pCores.isEmpty ? 0 : pCores.map(\.usage).reduce(0, +) / Double(pCores.count)

        // Restore + verify before tearing the workers down, so every segment doubles as a
        // restore-cleanliness check.
        var restoreClean = true
        var residual = 0
        if let c = controller {
            c.setMode(.off)
            let offStatus = c.status
            restoreClean = offStatus.lastRestoreClean && offStatus.residualProcessCount == 0
            residual = offStatus.residualProcessCount
            c.shutdown()
        }
        let priorities = workers.allPids.map { readPriority($0) ?? -1 }
        guard samples.count >= 3, Set(samples).count >= 3 else {
            killWorkers(workers)
            fputs("error: missing or stale load power readings. No report generated.\n", stderr)
            exit(3)
        }
        if priorities != originalPriorities || priorities.contains(-1) {
            restoreClean = false
        }

        let segment = WorkloadSegment(
            cycle: cycle,
            mode: mode,
            baselineMedianW: codeSign(baselineMedian),
            samplesW: samples.map { codeSign($0) },
            powerMedianW: codeSign(median(samples)),
            powerMeanW: codeSign(mean(samples)),
            powerMinW: codeSign(samples.min() ?? 0),
            powerMaxW: codeSign(samples.max() ?? 0),
            deltaOverBaselineW: codeSign(median(samples) - baselineMedian),
            durationSeconds: codeSign(elapsed, 2),
            workerCPUSeconds: codeSign(workerCPUSeconds, 2),
            workerCoreEquivalents: codeSign(workerCPUSeconds / max(elapsed, 0.001), 2),
            eClusterBusy: codeSign(eBusy),
            pClusterBusy: codeSign(pBusy),
            cpuBusy: codeSign(cpuSample.overall),
            memoryUsedGB: codeSign(Double(memory.usedBytes) / 1_073_741_824.0, 2),
            managedProcessCount: engineStatus?.managedProcessCount ?? 0,
            frozenGroupCount: engineStatus?.frozenGroupCount ?? 0,
            restoreClean: restoreClean,
            residualProcessCount: residual,
            prioritiesAfterOff: priorities
        )
        segments.append(segment)
        killWorkers(workers)

        print(String(format: "  cycle %d · %@: baseline %.1f W → load %.1f W (Δ %+.1f W) · workers %.2f cores · E %.0f%% / P %.0f%%",
                     cycle + 1, mode.label, baselineMedian, median(samples), median(samples) - baselineMedian,
                     workerCPUSeconds / max(elapsed, 0.001), eBusy * 100, pBusy * 100))
    }
}

let baselineMedianW = median(baselines.flatMap(\.samplesW))

var summaries: [ModeSummary] = []
for mode in BenchMode.allCases {
    let modeSegments = segments.filter { $0.mode == mode }
    guard !modeSegments.isEmpty else { continue }
    let cycleMedians = modeSegments.map(\.powerMedianW)
    let allSamples = modeSegments.flatMap(\.samplesW)
    let powerMedian = median(cycleMedians)
    let deltas = modeSegments.map(\.deltaOverBaselineW)
    let delta = median(deltas)
    summaries.append(ModeSummary(
        mode: mode,
        label: mode.label,
        cycleMediansW: cycleMedians,
        powerMedianW: codeSign(powerMedian),
        powerMeanW: codeSign(mean(allSamples)),
        powerP25W: codeSign(quantile(allSamples, 0.25)),
        powerP75W: codeSign(quantile(allSamples, 0.75)),
        deltaOverBaselineW: codeSign(delta),
        deltaOverBaselinePercent: codeSign(delta / max(powerMedian - delta, 0.1) * 100),
        workerCoreEquivalents: codeSign(median(modeSegments.map(\.workerCoreEquivalents))),
        eClusterBusy: codeSign(median(modeSegments.map(\.eClusterBusy))),
        pClusterBusy: codeSign(median(modeSegments.map(\.pClusterBusy))),
        runtimeHoursAtFullCharge: 0,
        runtimeGainHoursVsDefault: 0,
        runtimeGainPercentVsDefault: 0,
        runtimeGainMinutesVsDefault: 0
    ))
}

guard let defaultSummary = summaries.first(where: { $0.mode == .default }) else {
    fputs("error: default mode missing\n", stderr)
    exit(3)
}
for index in summaries.indices {
    let hours = usableEnergyWh / max(summaries[index].powerMedianW, 0.1)
    let defaultHours = usableEnergyWh / max(defaultSummary.powerMedianW, 0.1)
    summaries[index].runtimeHoursAtFullCharge = codeSign(hours, 2)
    summaries[index].runtimeGainHoursVsDefault = codeSign(hours - defaultHours, 2)
    summaries[index].runtimeGainPercentVsDefault = codeSign((hours - defaultHours) / defaultHours * 100, 1)
    summaries[index].runtimeGainMinutesVsDefault = codeSign((hours - defaultHours) * 60, 0)
}

let extremeSummary = summaries.first { $0.mode == .extreme }
let efficiencySummary = summaries.first { $0.mode == .efficiency }
let extremeVsEfficiencyHours = (extremeSummary?.runtimeHoursAtFullCharge ?? 0) - (efficiencySummary?.runtimeHoursAtFullCharge ?? 0)
let extremeVsEfficiencyPct: Double = {
    guard let e = efficiencySummary, e.runtimeHoursAtFullCharge > 0 else { return 0 }
    return extremeVsEfficiencyHours / e.runtimeHoursAtFullCharge * 100
}()

let summary = Summary(
    usableEnergyWh: codeSign(usableEnergyWh, 2),
    baselineMedianW: codeSign(baselineMedianW),
    modes: summaries,
    extremeVsEfficiencyGainHours: codeSign(extremeVsEfficiencyHours, 2),
    extremeVsEfficiencyGainPercent: codeSign(extremeVsEfficiencyPct, 1),
    extremeVsEfficiencyGainMinutes: codeSign(extremeVsEfficiencyHours * 60, 0)
)

let formatter = ISO8601DateFormatter()
let hardwareMeta = HardwareMeta(
    chipName: hardware.chipName,
    family: hardware.family,
    tier: hardware.tier,
    performanceCores: hardware.performanceCores,
    efficiencyCores: hardware.efficiencyCores,
    memoryGB: Int(hardware.memoryBytes / 1_073_741_824),
    osVersion: hardware.osVersion,
    strategyName: strategy.name,
    strategy: strategy
)
let batteryMeta = BatteryMeta(
    percentage: initialBattery.percentage,
    rawCurrentCapacity: initialBattery.rawCurrentCapacity,
    fullChargeCapacity: initialBattery.fullChargeCapacity,
    designCapacity: initialBattery.designCapacity,
    voltageV: initialBattery.voltage.map { codeSign($0 / 1000.0, 3) },
    health: initialBattery.health.map { codeSign($0, 4) },
    cycleCount: initialBattery.cycleCount,
    isExternalPower: initialBattery.isExternalPower,
    usableEnergyWh: codeSign(usableEnergyWh, 2),
    designEnergyWh: designEnergyWh.map { codeSign($0, 2) },
    powerWatts: initialBattery.powerWatts.map { codeSign($0, 1) }
)
let report = Report(
    tool: "eco-bench 1.4.1",
    timestamp: formatter.string(from: Date()),
    hostname: Host.current().localizedName ?? "Mac",
    hardware: hardwareMeta,
    battery: batteryMeta,
    methodology: [
        "power": "BatteryReader (SMC PSTR when available, otherwise battery or adapter telemetry), sampled at 2 Hz; 0.5 s cadence.",
        "protocol": "Before every workload segment, a worker-free baseline segment is measured on the same machine; workload power is the median of samples after warmup; every segment is preceded by its own interleaved baseline.",
        "workload": "\(options.frontWorkers) /usr/bin/yes workers in a foreground app group + \(options.backgroundWorkers) /usr/bin/yes workers in a background app group. Default: all at normal priority. Efficiency: all at PRIO_DARWIN_BG. Extreme: all at PRIO_DARWIN_BG, background group frozen with the real heartbeat pulse, foreground group throttled by the real one-core token bucket.",
        "isolation": "The real EcoCore engine is applied only to the benchmark child processes through its injection seams. No other process on the machine is touched.",
        "runtime": "Estimated runtime = usable full-charge energy (fullChargeCapacity × voltage) ÷ median whole-system power; relative gains compare modes under the same measured ambient load.",
        "limitations": "AC input power is used as the load power proxy (slightly conservative: it includes adapter conversion loss). Display, battery discharge curve, thermal throttling over long sessions and changes in the Mac's ambient workload are not modelled; absolute runtime will differ when background activity changes.",
        "restore": "Every segment switches the engine to off synchronously and records whether all workers returned to their original priorities with zero residual processes."
    ],
    options: [
        "backgroundWorkers": options.backgroundWorkers,
        "frontWorkers": options.frontWorkers,
        "cycles": options.cycles,
        "baselineSeconds": Int(options.baselineSeconds),
        "warmupSeconds": Int(options.warmupSeconds),
        "measureSeconds": Int(options.measureSeconds)
    ],
    baselines: baselines,
    segments: segments,
    summary: summary
)

let outputURL = URL(fileURLWithPath: options.output)
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
try encoder.encode(report).write(to: outputURL)

print("")
print("Summary — usable full-charge energy \(String(format: "%.2f", usableEnergyWh)) Wh · ambient baseline \(String(format: "%.1f", baselineMedianW)) W")
print("mode            power(med)  Δ vs baseline  worker cores  E busy  P busy  runtime @ full charge  vs default")
for item in summaries {
    print(String(format: "%-14@  %6.1f W   %+6.1f W        %5.2f         %4.0f%%   %4.0f%%   %5.2f h  (%+5.0f min, %+5.1f%%)",
                 item.label as NSString,
                 item.powerMedianW,
                 item.deltaOverBaselineW,
                 item.workerCoreEquivalents,
                 item.eClusterBusy * 100,
                 item.pClusterBusy * 100,
                 item.runtimeHoursAtFullCharge,
                 item.runtimeGainMinutesVsDefault,
                 item.runtimeGainPercentVsDefault))
}
let allRestoreClean = segments.allSatisfy { $0.restoreClean }
print(String(format: "extreme vs efficiency: %+.2f h (%+.0f min, %+.1f%%)", extremeVsEfficiencyHours, extremeVsEfficiencyHours * 60, extremeVsEfficiencyPct))
print("restore cleanliness across all segments: \(allRestoreClean ? "PASS (0 residual)" : "FAIL")")
print("wrote \(options.output)")