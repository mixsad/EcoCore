import Foundation
import AppKit
import Combine

/// Observable bridge between EcoCoreKit's engine/sampler and SwiftUI.
@MainActor
public final class DashboardModel: ObservableObject {
    @Published public private(set) var mode: EcoMode = .off
    @Published public private(set) var batteryPercentage: Double = 0
    @Published public private(set) var hasBattery: Bool = false
    @Published public private(set) var metrics: SystemMetrics
    @Published public private(set) var status = EngineStatus()
    @Published public private(set) var powerHistory: [Double] = []
    @Published public private(set) var cpuHistory: [Double] = []
    @Published public private(set) var memoryHistory: [Double] = []
    @Published public private(set) var batteryHistory: [Double] = []

    private let controller: ModeControlling?
    private let sampler: MetricsSampler?
    private let historyLimit = 96
    private let modeDefaultsKey = "ecocore.mode"
    private var timer: Timer?
    private let sampleQueue = DispatchQueue(label: "app.ecocore.metrics", qos: .utility)
    private var isStarted = false
    /// Increments on every user-initiated switch so late status reads from an older switch
    /// can never overwrite a newer selection (e.g. rapid efficiency → extreme → off clicks).
    private var switchGeneration: UInt64 = 0
    private(set) var comparison = PowerComparison()
    @Published private(set) var panelVisible = false
    private var sampling = false
    private var latestBattery: BatterySnapshot?
    private var activationObserver: NSObjectProtocol?

    /// Static presentation for previews and layout tests, with no engine or recovery side effects.
    init(metrics: SystemMetrics, status: EngineStatus, comparison: PowerComparison,
         cpuHistory: [Double], memoryHistory: [Double]) {
        controller = nil
        sampler = nil
        self.metrics = metrics
        self.status = status
        self.mode = status.mode
        self.comparison = comparison
        batteryPercentage = metrics.battery.percentage
        hasBattery = metrics.battery.isAvailable
        powerHistory = comparison.samples
        self.cpuHistory = cpuHistory
        self.memoryHistory = memoryHistory
    }

    public init() {
        FrontmostTracker.shared.start()
        let hardware = HardwareProfile.current()
        let sampler = MetricsSampler(hardware: hardware)
        self.sampler = sampler
        let controller = ModeController(strategy: hardware.strategy)
        self.controller = controller
        let first = sampler.sample()
        self.metrics = first
        self.batteryPercentage = first.battery.percentage
        self.hasBattery = first.battery.isAvailable
        self.status = controller.status

        EcoLifecycle.shared.setShutdownHandler { [weak controller] in
            controller?.shutdown()
            UserDefaults.standard.set(EcoMode.off.rawValue, forKey: "ecocore.mode")
        }
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        FrontmostTracker.shared.start()

        // Crash recovery: if the app died while a mode was active, re-apply it.
        if let raw = UserDefaults.standard.string(forKey: modeDefaultsKey),
           let saved = EcoMode(rawValue: raw), saved != .off,
           let controller {
            mode = saved
            controller.setMode(saved)
            scheduleStatusRefresh(for: saved, generation: switchGeneration)
        }

        comparison.begin(mode: mode, at: Date())
        if mode == .off {
            comparison.record(metrics.battery, at: metrics.timestamp, mode: mode, status: status)
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.mode == .extreme else { return }
                FrontmostTracker.shared.refresh()
                self.controller?.refreshNow()
            }
        }
        scheduleSampling()
    }

    func panelVisibilityChanged(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        scheduleSampling()
        if visible {
            if let controller { status = controller.status }
            if let latestBattery { metrics.battery = latestBattery }
            powerHistory = comparison.samples
            memoryHistory = []
            cpuHistory = []
            batteryHistory = []
            tick()
        }
    }

    private func scheduleSampling() {
        guard isStarted else { return }
        let interval = comparison.interval(visible: panelVisible, at: Date())
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let timer = Timer(fire: Date().addingTimeInterval(interval), interval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        timer.tolerance = interval == PowerComparison.quickInterval ? 0.2 : 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func setMode(_ newMode: EcoMode) {
        guard newMode != mode else { return }
        comparison.begin(mode: newMode, at: Date())
        powerHistory = []
        scheduleSampling()
        mode = newMode
        switchGeneration &+= 1
        let generation = switchGeneration
        UserDefaults.standard.set(newMode.rawValue, forKey: modeDefaultsKey)

        guard let controller else {
            status = EngineStatus(mode: newMode, lastUpdated: Date())
            return
        }
        controller.setMode(newMode)

        if newMode == .off {
            // ModeController.setMode(.off) is synchronous: every frozen/throttled/demoted
            // process is already restored and verified when this returns.
            status = controller.status
            return
        }

        scheduleStatusRefresh(for: newMode, generation: generation)
    }

    public func shutdown() {
        isStarted = false
        if let observer = activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            activationObserver = nil
        }
        timer?.invalidate()
        timer = nil
        switchGeneration &+= 1
        controller?.shutdown()
        UserDefaults.standard.set(EcoMode.off.rawValue, forKey: modeDefaultsKey)
        mode = .off
        status = controller?.status ?? EngineStatus(mode: .off, lastUpdated: Date())
    }

    public func refreshNow() {
        controller?.refreshNow()
        status = controller?.status ?? status
        tick()
    }

    private func scheduleStatusRefresh(for expected: EcoMode, generation: UInt64) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.switchGeneration == generation, self.mode == expected else { return }
            let raw = self.controller?.status ?? EngineStatus(mode: expected, lastUpdated: Date())
            if raw.mode == expected { self.status = raw }
        }
    }

    private func tick() {
        guard isStarted, !sampling, let sampler else { return }
        sampling = true
        let visible = panelVisible
        let selection = switchGeneration
        if visible { FrontmostTracker.shared.refresh() }
        sampleQueue.async { [weak self] in
            let now = Date()
            let sample = visible ? sampler.sample() : nil
            let battery = sample?.battery ?? MetricsSampler.samplePower()
            DispatchQueue.main.async {
                guard let self else { return }
                self.sampling = false
                guard self.isStarted, selection == self.switchGeneration else { return }
                let status = self.controller?.status ?? self.status
                // Closing a panel during a read must not throw away a valid measurement.
                self.recordPower(battery, at: now, status: status)
                guard self.panelVisible else { return }
                if let sample {
                    self.apply(sample)
                } else {
                    // The panel opened while a power-only sample was in flight.
                    self.tick()
                }
            }
        }
    }

    func recordPower(_ battery: BatterySnapshot, at now: Date, status: EngineStatus) {
        latestBattery = battery
        comparison.record(battery, at: now, mode: mode, status: status)
        scheduleSampling()
        if batteryPercentage != battery.percentage { batteryPercentage = battery.percentage }
        if hasBattery != battery.isAvailable { hasBattery = battery.isAvailable }
        if panelVisible { self.status = status }
    }

    private func apply(_ sample: SystemMetrics) {
        metrics = sample
        if sample.battery.powerCounter != nil && !comparison.samples.isEmpty {
            powerHistory = comparison.samples
        } else if let watts = sample.battery.powerWatts, watts.isFinite, watts > 0 {
            append(&powerHistory, value: watts)
        }
        let usedFraction = sample.memory.totalBytes > 0
            ? Double(sample.memory.usedBytes) / Double(sample.memory.totalBytes)
            : 0
        append(&cpuHistory, value: sample.cpuPressure)
        append(&memoryHistory, value: usedFraction)
        append(&batteryHistory, value: sample.battery.percentage)
    }

    private func append(_ array: inout [Double], value: Double) {
        array.append(value)
        if array.count > historyLimit {
            array.removeFirst(array.count - historyLimit)
        }
    }
}