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
    private var lastBatteryRefresh = Date()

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
        seedHistories(with: first)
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

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    public func setMode(_ newMode: EcoMode) {
        guard newMode != mode else { return }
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

        status = EngineStatus(mode: newMode, lastUpdated: Date())
        scheduleStatusRefresh(for: newMode, generation: generation)
    }

    public func shutdown() {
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
            self.status = raw.mode == expected ? raw : EngineStatus(mode: expected, lastUpdated: Date())
        }
    }

    private func seedHistories(with metrics: SystemMetrics) {
        let power = metrics.battery.powerWatts ?? 0
        let usedFraction = metrics.memory.totalBytes > 0
            ? Double(metrics.memory.usedBytes) / Double(metrics.memory.totalBytes)
            : 0
        powerHistory = Array(repeating: power, count: historyLimit)
        cpuHistory = Array(repeating: metrics.cpuPressure, count: historyLimit)
        memoryHistory = Array(repeating: usedFraction, count: historyLimit)
        batteryHistory = Array(repeating: metrics.battery.percentage, count: historyLimit)
    }

    private func tick() {
        guard let sampler else { return }
        let now = Date()
        let panelVisible = isPanelOnScreen()

        if panelVisible {
            // Panel open: refresh everything at 1 Hz for the dashboard.
            lastBatteryRefresh = now
            FrontmostTracker.shared.refresh()
            status = controller?.status ?? status
            sampleQueue.async { [weak self] in
                let sample = sampler.sample()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.apply(sample)
                    if let controller = self.controller {
                        self.status = controller.status
                    }
                }
            }
        } else {
            // Panel hidden: never publish metrics/status here. Publishing them forces SwiftUI
            // to re-render the hidden MenuBarExtra glass panel every second, which cost ~30% CPU
            // on M1 Pro even in "off" mode. The menu bar only needs a cheap battery-only refresh.
            guard now.timeIntervalSince(lastBatteryRefresh) >= 30 else { return }
            lastBatteryRefresh = now
            sampleQueue.async { [weak self] in
                let battery = BatteryReader.read()
                DispatchQueue.main.async {
                    guard let self, let battery else { return }
                    let pct = battery.percentage
                    if self.batteryPercentage != pct {
                        self.batteryPercentage = pct
                    }
                    let hasBattery = battery.isAvailable
                    if self.hasBattery != hasBattery {
                        self.hasBattery = hasBattery
                    }
                }
            }
        }
    }

    /// True only while the MenuBarExtra window (400×473 pt) is actually on a screen. macOS keeps
    /// the hidden panel window alive off-screen (negative / far-away coordinates), so `isVisible`
    /// alone is not enough.
    private func isPanelOnScreen() -> Bool {
        // `NSApp` is nil while SwiftUI constructs the App (start() runs in EcoCoreApp.init).
        guard let app = NSApp else { return false }
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        guard !visibleFrames.isEmpty else { return false }
        return app.windows.contains { window in
            guard window.isVisible else { return false }
            let frame = window.frame
            guard frame.width >= 300, frame.width <= 600,
                  frame.height >= 300, frame.height <= 700 else { return false }
            return visibleFrames.contains { $0.intersects(frame) }
        }
    }

    private func apply(_ sample: SystemMetrics) {
        metrics = sample
        let pct = sample.battery.percentage
        if batteryPercentage != pct {
            batteryPercentage = pct
        }
        let hasBattery = sample.battery.isAvailable
        if self.hasBattery != hasBattery {
            self.hasBattery = hasBattery
        }
        let power = sample.battery.powerWatts ?? 0
        let usedFraction = sample.memory.totalBytes > 0
            ? Double(sample.memory.usedBytes) / Double(sample.memory.totalBytes)
            : 0
        append(&powerHistory, value: power)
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