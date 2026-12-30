import Foundation
import Darwin
import CProc

/// Snapshot of what the engine is doing right now. Polled by the UI once per second.
public struct EngineStatus: Sendable, Equatable {
    public var mode: EcoMode
    public var managedProcessCount: Int
    public var frozenGroupCount: Int
    public var frozenProcessCount: Int
    public var isThrottling: Bool
    public var isAudioPaused: Bool
    /// True when audio is active but could not be attributed to a process, so the engine
    /// paused freezing and throttling globally instead of only protecting the audio app.
    public var isAudioGlobalPause: Bool
    public var frontmostAppName: String?
    public var lastUpdated: Date
    public var lastError: String?
    /// True when the last restore was verified and every touched process is back at normal priority.
    public var lastRestoreClean: Bool
    /// Processes still left at background priority while restoring (should be 0).
    public var residualProcessCount: Int

    public init(
        mode: EcoMode = .off,
        managedProcessCount: Int = 0,
        frozenGroupCount: Int = 0,
        frozenProcessCount: Int = 0,
        isThrottling: Bool = false,
        isAudioPaused: Bool = false,
        isAudioGlobalPause: Bool = false,
        frontmostAppName: String? = nil,
        lastUpdated: Date = .distantPast,
        lastError: String? = nil,
        lastRestoreClean: Bool = true,
        residualProcessCount: Int = 0
    ) {
        self.mode = mode
        self.managedProcessCount = managedProcessCount
        self.frozenGroupCount = frozenGroupCount
        self.frozenProcessCount = frozenProcessCount
        self.isThrottling = isThrottling
        self.isAudioPaused = isAudioPaused
        self.isAudioGlobalPause = isAudioGlobalPause
        self.frontmostAppName = frontmostAppName
        self.lastUpdated = lastUpdated
        self.lastError = lastError
        self.lastRestoreClean = lastRestoreClean
        self.residualProcessCount = residualProcessCount
    }
}

public protocol ModeControlling: AnyObject {
    var status: EngineStatus { get }
    func setMode(_ mode: EcoMode)
    func refreshNow()
    func shutdown()
}

/// Injection seam for tests: every system interaction the engine needs.
public struct EngineRuntime {
    public var scan: () -> [ProcessEntry]
    public var makeGroups: ([ProcessEntry]) -> [AppGroup]
    public var frontmost: () -> FrontmostApp?
    public var audioActive: () -> Bool
    public var setBackground: (pid_t, Bool) -> Bool
    public var signal: (pid_t, Int32) -> Void
    public var alive: (pid_t) -> Bool
    public var cpuTimeNs: (pid_t) -> UInt64?
    public var monotonicMs: () -> Double
    /// Current BSD scheduling priority of a process (`ps -o pri`); low values (≤ 4) mean
    /// `PRIO_DARWIN_BG`. Used to avoid touching processes that were already background and to
    /// verify that restore really happened. `nil` when unavailable.
    public var priority: (pid_t) -> Int32?
    /// PIDs currently producing audio output or capturing microphone input (macOS 14.4+);
    /// empty when attribution is unavailable.
    public var audioActivePids: () -> Set<pid_t>
    /// Process start time (microseconds since the epoch): with the pid, a process identity that
    /// survives pid reuse. `nil` when unavailable.
    public var startTime: (pid_t) -> UInt64?
    /// Parent of a process missing from `scan`, such as the root-owned `login` between a terminal
    /// and its shell.
    public var parent: (pid_t) -> pid_t?
    /// Where touched processes are recorded for recovery after a SIGKILL; `nil` disables it.
    public var recordURL: URL?

    public init(
        scan: @escaping () -> [ProcessEntry],
        makeGroups: @escaping ([ProcessEntry]) -> [AppGroup],
        frontmost: @escaping () -> FrontmostApp?,
        audioActive: @escaping () -> Bool,
        setBackground: @escaping (pid_t, Bool) -> Bool,
        signal: @escaping (pid_t, Int32) -> Void,
        alive: @escaping (pid_t) -> Bool,
        cpuTimeNs: @escaping (pid_t) -> UInt64?,
        monotonicMs: @escaping () -> Double,
        priority: @escaping (pid_t) -> Int32? = { _ in nil },
        audioActivePids: @escaping () -> Set<pid_t> = { [] },
        startTime: @escaping (pid_t) -> UInt64? = { _ in nil },
        parent: @escaping (pid_t) -> pid_t? = { _ in nil },
        recordURL: URL? = nil
    ) {
        self.scan = scan
        self.makeGroups = makeGroups
        self.frontmost = frontmost
        self.audioActive = audioActive
        self.setBackground = setBackground
        self.signal = signal
        self.alive = alive
        self.cpuTimeNs = cpuTimeNs
        self.monotonicMs = monotonicMs
        self.priority = priority
        self.audioActivePids = audioActivePids
        self.startTime = startTime
        self.parent = parent
        self.recordURL = recordURL
    }

    public static func live() -> EngineRuntime {
        let scanner = ProcessScanner()
        FrontmostTracker.shared.start()
        return EngineRuntime(
            scan: { scanner.scan() },
            makeGroups: { scanner.groups(from: $0) },
            // Lock-protected snapshot updated on the main thread. The engine never blocks on the
            // main thread, so synchronous off/shutdown can never deadlock against a live tick.
            frontmost: { FrontmostTracker.shared.snapshot },
            audioActive: { AudioActivity.isAnyIOActive() },
            setBackground: { pid, background in EcoSys.setBackground(pid, background: background) },
            signal: { pid, signal in _ = kill(pid, signal) },
            alive: { pid in ec_is_alive(pid) == 1 },
            cpuTimeNs: { pid in EcoSys.cpuTimeNs(pid) },
            monotonicMs: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 },
            priority: { pid in EcoSys.priority(pid) },
            audioActivePids: { AudioActivity.activeIOPIDs() },
            startTime: { pid in EcoSys.startTime(pid) },
            parent: { pid in EcoSys.parent(pid) },
            recordURL: RestoreRecord.defaultURL
        )
    }
}

enum EcoSys {
    /// `pbi_priority` ≤ 4 means the process is running at `PRIO_DARWIN_BG` priority.
    static let backgroundPriorityCeiling: Int32 = 4

    static func setBackground(_ pid: pid_t, background: Bool) -> Bool {
        let who = id_t(UInt32(bitPattern: pid))
        return setpriority(PRIO_DARWIN_PROCESS, who, background ? PRIO_DARWIN_BG : 0) == 0
    }

    static func priority(_ pid: pid_t) -> Int32? {
        var value: Int32 = 0
        return ec_pid_priority(pid, &value) == 0 ? value : nil
    }

    static func startTime(_ pid: pid_t) -> UInt64? {
        var ppid: pid_t = 0, start: UInt64 = 0
        return ec_proc_origin(pid, &ppid, &start) == 0 ? start : nil
    }

    static func parent(_ pid: pid_t) -> pid_t? {
        var ppid: pid_t = 0, start: UInt64 = 0
        return ec_proc_origin(pid, &ppid, &start) == 0 ? ppid : nil
    }

    static func cpuTimeNs(_ pid: pid_t) -> UInt64? {
        var total: UInt64 = 0
        return ec_task_cpu_time(pid, &total) == 0 ? total : nil
    }
}

/// Drives the efficiency-core band clamp, background freezing and the single-core foreground
/// throttle. All mutable state lives on a private serial queue.
public final class ModeController: ModeControlling {
    private let runtime: EngineRuntime
    private let config: EcoConfig
    private let tickInterval: TimeInterval
    public let strategy: StrategyProfile
    private let queue = DispatchQueue(label: "app.ecocore.engine", qos: .utility)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let statusLock = NSLock()
    private var _status = EngineStatus()
    private let selfPID: pid_t = getpid()
    private let myUID: uid_t = getuid()

    public var status: EngineStatus {
        statusLock.lock()
        defer { statusLock.unlock() }
        return _status
    }

    private var timer: DispatchSourceTimer?
    /// Actual timer period for the current mode (see `timerInterval(for:)`).
    private var activeInterval: TimeInterval
    /// Retries are exhausted; only waiting for the remaining processes to exit.
    private var isTimerSlow = false
    private var currentMode: EcoMode = .off
    private var tickIndex = 0

    /// Processes we demoted with PRIO_DARWIN_BG; restored when leaving a mode or quitting.
    private var clampedPids = Set<pid_t>()
    /// Processes that were already running at background priority before we first saw them.
    /// They are never touched, so restoring can never promote them above their original state.
    private var originalBackgroundPids = Set<pid_t>()
    /// Pids whose priority still needs to be verified after a restore. While non-empty the
    /// engine keeps a lightweight verification timer running and retries until clean.
    private var pendingRestoreCheck = Set<pid_t>()
    /// Verification passes since the last restore. A process that put *itself* in the background
    /// cannot be recovered from outside, so retries stop at the limit and it stays reported.
    private var restoreAttempts = 0
    private let maxRestoreAttempts = 20
    /// Identity of every process we demoted or stopped, and what `recordURL` currently holds.
    private var records: [pid_t: RestoreRecord] = [:]
    private var savedRecords: [pid_t: RestoreRecord] = [:]
    private var recordError: String?
    /// When the processes restored last had been demoted; kept for a moment after the restore.
    /// A fork in flight has already copied the background state but shows up in a scan only later,
    /// and a restore that hits a process in the middle of an exec is lost.
    private var restoredParents: [pid_t: ClosedRange<UInt64>] = [:]
    private var lateSweepsLeft = 0
    /// Background app groups paused in extreme mode.
    private struct FrozenGroup {
        var pids: [pid_t]
        var runningPulse: Bool
    }
    private var frozenGroups: [String: FrozenGroup] = [:]
    /// Foreground pids suspended by the one-core throttle.
    private var throttleStoppedPids = Set<pid_t>()
    private var throttleModel: CoreThrottleModel
    private var lastCPUTime: [pid_t: UInt64] = [:]
    private var lastTickMs: Double?
    private var lastForegroundGroupID: String?
    private var lastFrontmost: FrontmostApp?
    private var cachedEntries: [ProcessEntry] = []
    private var cachedGroups: [AppGroup] = []
    private var audioActive = false

    public init(
        runtime: EngineRuntime = .live(),
        config: EcoConfig = .load(),
        tickInterval: TimeInterval = 0.1,
        strategy: StrategyProfile? = nil
    ) {
        self.runtime = runtime
        self.config = config
        self.tickInterval = max(0.01, tickInterval)
        self.activeInterval = max(0.01, tickInterval)
        let resolved = strategy ?? HardwareProfile.current().strategy
        self.strategy = resolved
        self.throttleModel = CoreThrottleModel(
            cores: resolved.foregroundBudgetCores,
            maxDebtMs: resolved.maxDebtMs
        )
        queue.setSpecific(key: queueKey, value: true)
        queue.sync { recoverLocked() }
    }

    deinit {
        timer?.cancel()
        _ = restoreEverythingLocked()
    }

    // MARK: - ModeControlling

    /// Switching to `.off` is synchronous: by the time this call returns, frozen processes have
    /// been resumed, throttled processes released and background priorities cleared.
    public func setMode(_ mode: EcoMode) {
        if mode == .off {
            if DispatchQueue.getSpecific(key: queueKey) != nil {
                transitionLocked(to: .off)
            } else {
                queue.sync { [self] in transitionLocked(to: .off) }
            }
        } else {
            queue.async { [weak self] in
                self?.transitionLocked(to: mode)
            }
        }
    }

    public func refreshNow() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.currentMode == .off {
                self.serviceRestoreLocked()
                return
            }
            self.tickLocked()
        }
    }

    public func shutdown() {
        let block = { [self] in
            stopTimerLocked()
            _ = restoreEverythingLocked()
            // Immediate setpriority is synchronous; a couple of short retries make sure nothing
            // is left behind even if a process was mid-exit during the first pass.
            for _ in 0..<10 where lateSweepsLeft > 0 {
                usleep(10_000)
                sweepLateChildrenLocked()
            }
            var attempts = 0
            while !pendingRestoreCheck.isEmpty && attempts < 3 {
                usleep(10_000)
                _ = verifyRestoreLocked()
                attempts += 1
            }
            restoredParents.removeAll()
            lateSweepsLeft = 0
            currentMode = .off
            publishOffStatusLocked()
        }
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            block()
        } else {
            queue.sync(execute: block)
        }
    }

    // MARK: - Crash recovery

    /// Undoes whatever a previous, killed instance left behind.
    private func recoverLocked() {
        guard let url = runtime.recordURL else { return }
        savedRecords = RestoreRecord.load(from: url)
        guard !savedRecords.isEmpty else { return }
        records = savedRecords.filter { $0.key > 1 && runtime.startTime($0.key) == $0.value.startTime }
        for (pid, record) in records {
            runtime.signal(pid, SIGCONT)
            if record.demotedAt != nil { clampedPids.insert(pid) }
        }
        _ = restoreEverythingLocked()
        if !pendingRestoreCheck.isEmpty || lateSweepsLeft > 0 { startTimerLocked() }
        publishOffStatusLocked()
    }

    /// Records processes before they are demoted or stopped. Returns the pids that may be
    /// touched: anything that could not be recorded must be left alone.
    /// `inherited`: background since birth, so the start time is the demotion time.
    @discardableResult
    private func recordLocked(_ pids: [pid_t], demoting: Bool, inherited: Bool = false) -> [pid_t] {
        var ready: [pid_t] = []
        for pid in pids {
            if let known = records[pid], !demoting || known.demotedAt != nil {
                ready.append(pid)
            } else if let start = runtime.startTime(pid) {
                // A repeated restore keeps the original demotion time: older children are not ours.
                let since = inherited ? restoredParents[pid]?.lowerBound ?? start : Self.nowMicros()
                records[pid] = RestoreRecord(pid: pid, startTime: start, demotedAt: demoting ? since : nil)
                ready.append(pid)
            } else if runtime.recordURL == nil {
                ready.append(pid)
            }
        }
        return saveRecordsLocked() ? ready : []
    }

    /// Writes the record only when the set changed.
    private func saveRecordsLocked() -> Bool {
        guard let url = runtime.recordURL, records != savedRecords else {
            recordError = nil
            return true
        }
        do {
            try RestoreRecord.save(records, to: url)
            savedRecords = records
            recordError = nil
            return true
        } catch {
            recordError = error.localizedDescription
            return false
        }
    }

    private static func nowMicros() -> UInt64 {
        UInt64(Date().timeIntervalSince1970 * 1_000_000)
    }

    // MARK: - State transitions

    private func transitionLocked(to mode: EcoMode) {
        guard mode != currentMode else {
            if mode == .off { serviceRestoreLocked() }
            return
        }
        _ = restoreEverythingLocked()
        currentMode = mode
        tickIndex = 0
        audioActive = false
        cachedEntries = []
        cachedGroups = []
        lastFrontmost = nil
        lastForegroundGroupID = nil
        lastTickMs = nil
        throttleModel.reset()

        if mode == .off {
            if pendingRestoreCheck.isEmpty && lateSweepsLeft == 0 {
                stopTimerLocked()
            } else {
                // Keep a slow timer alive until every touched process is verified restored.
                startTimerLocked()
            }
            publishOffStatusLocked()
        } else {
            startTimerLocked()
            tickLocked()
        }
    }

    /// Extreme mode needs 100 ms granularity for the foreground token bucket. Efficiency mode
    /// only applies background priorities on scan cadence, so ticking at 10 Hz there was pure
    /// wakeup/polling overhead (including a ~1.4 ms CoreAudio device query per tick). Run it at
    /// roughly 1 Hz instead: the first tick happens synchronously in `transitionLocked`, so
    /// switching modes still applies immediately, and rescans still follow `strategy.scanInterval`.
    private func timerInterval(for mode: EcoMode) -> TimeInterval {
        switch mode {
        case .extreme:
            return tickInterval
        case .efficiency:
            return max(tickInterval, min(strategy.scanInterval, 1.0))
        case .off:
            // Post-restore late sweeps and verification run at normal tick cadence; once retries
            // are exhausted `slow: true` switches to a much slower verification timer.
            return tickInterval
        }
    }

    private func startTimerLocked(slow: Bool = false) {
        stopTimerLocked()
        isTimerSlow = slow
        activeInterval = slow ? tickInterval * 50 : timerInterval(for: currentMode)
        let interval = activeInterval
        let leewayMs = interval >= 0.5 ? 50 : 5
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .milliseconds(leewayMs)
        )
        source.setEventHandler { [weak self] in
            self?.tickLocked()
        }
        source.resume()
        timer = source
    }

    private func stopTimerLocked() {
        timer?.cancel()
        timer = nil
    }

    private func setStatusLocked(_ status: EngineStatus) {
        statusLock.lock()
        _status = status
        statusLock.unlock()
    }

    private func publishOffStatusLocked() {
        setStatusLocked(EngineStatus(
            mode: .off,
            managedProcessCount: 0,
            frozenGroupCount: 0,
            frozenProcessCount: 0,
            isThrottling: false,
            isAudioPaused: false,
            frontmostAppName: nil,
            lastUpdated: Date(),
            lastError: recordError,
            lastRestoreClean: pendingRestoreCheck.isEmpty,
            residualProcessCount: pendingRestoreCheck.count
        ))
    }

    /// Runs verification/retry in off state and stops the timer once everything is clean.
    private func serviceRestoreLocked() {
        if currentMode == .off, lateSweepsLeft > 0 { sweepLateChildrenLocked() }
        _ = verifyRestoreLocked()
        if currentMode == .off {
            if lateSweepsLeft == 0 {
                if pendingRestoreCheck.isEmpty {
                    stopTimerLocked()
                } else if restoreAttempts >= maxRestoreAttempts, !isTimerSlow {
                    startTimerLocked(slow: true)
                }
            }
            publishOffStatusLocked()
        }
    }

    // MARK: - Tick

    private func tickLocked() {
        if currentMode == .off {
            serviceRestoreLocked()
            return
        }
        if !pendingRestoreCheck.isEmpty, restoreAttempts < maxRestoreAttempts {
            _ = verifyRestoreLocked()
        }
        tickIndex += 1

        let scanEvery = max(1, Int((strategy.scanInterval / activeInterval).rounded()))
        if tickIndex == 1 || (tickIndex - 1) % scanEvery == 0 || cachedEntries.isEmpty {
            let entries = scanOwnedLocked()
            cachedEntries = entries
            cachedGroups = runtime.makeGroups(entries.filter { !$0.isProtected })
            pruneDeadLocked()
            adoptInheritedLocked(entries)
            if tickIndex > 1 {
                restoredParents.removeAll()
                lateSweepsLeft = 0
            }
        }

        switch currentMode {
        case .off:
            break
        case .efficiency:
            applyEfficiencyLocked()
        case .extreme:
            applyExtremeLocked()
        }
    }

    private func pruneDeadLocked() {
        // Gone, or the pid now belongs to another process.
        let stale = records.filter { runtime.startTime($0.key) != $0.value.startTime }.keys
        for pid in stale {
            records.removeValue(forKey: pid)
            clampedPids.remove(pid)
            pendingRestoreCheck.remove(pid)
        }
        pendingRestoreCheck = pendingRestoreCheck.filter { runtime.alive($0) }
        clampedPids = clampedPids.filter { runtime.alive($0) }
        originalBackgroundPids = originalBackgroundPids.filter { runtime.alive($0) }
        for id in Array(frozenGroups.keys) {
            guard let frozen = frozenGroups[id] else { continue }
            let alivePids = frozen.pids.filter { runtime.alive($0) }
            if alivePids.isEmpty {
                frozenGroups.removeValue(forKey: id)
            } else if alivePids.count != frozen.pids.count {
                frozenGroups[id] = FrozenGroup(pids: alivePids, runningPulse: frozen.runningPulse)
            }
        }
        throttleStoppedPids = throttleStoppedPids.filter { runtime.alive($0) }
        let alivePids = Set(cachedEntries.map(\.pid))
        lastCPUTime = lastCPUTime.filter { alivePids.contains($0.key) }
    }

    private var neverDemote: Set<String> {
        Set(config.neverDemoteBundleIDs)
    }

    private func manageableEntriesLocked() -> [ProcessEntry] {
        let excluded = neverDemote
        return cachedEntries.filter { entry in
            if entry.isProtected { return false }
            if let id = entry.bundleIdentifier, excluded.contains(id) { return false }
            return true
        }
    }

    private func publishStatusLocked(
        frontmostName: String?,
        isThrottling: Bool,
        audioPaused: Bool,
        audioGlobalPause: Bool = false
    ) {
        var frozenPidCount = 0
        for frozen in frozenGroups.values { frozenPidCount += frozen.pids.count }
        setStatusLocked(EngineStatus(
            mode: currentMode,
            managedProcessCount: clampedPids.count,
            frozenGroupCount: frozenGroups.count,
            frozenProcessCount: frozenPidCount,
            isThrottling: isThrottling,
            isAudioPaused: audioPaused,
            isAudioGlobalPause: audioGlobalPause,
            frontmostAppName: frontmostName,
            lastUpdated: Date(),
            lastError: recordError,
            lastRestoreClean: pendingRestoreCheck.isEmpty,
            residualProcessCount: pendingRestoreCheck.count
        ))
    }

    /// PIDs that must keep normal scheduling priority while a mode is active.
    ///
    /// - `neverDemoteBundleIDs` always keeps its whole app group at normal priority.
    /// - Input methods keep normal priority so typing never lags behind background load.
    /// - On machines without an efficiency cluster (Intel / VMs), `PRIO_DARWIN_BG` only lowers
    ///   QoS with no E cores to absorb the drop: realtime audio producers and call/meeting apps
    ///   keep normal priority so playback and calls never crackle.
    /// - On Apple Silicon with E cores, background media apps are demoted like any other app
    ///   (they simply run on E cores). Only apps that are actually in a call right now, and a
    ///   frontmost app that is playing audio/video, keep normal priority so calls, screen
    ///   sharing and video playback never drop frames; idle chat/meeting windows no longer
    ///   escape power saving.
    private func protectedFromDemotionLocked(
        audioPids: Set<pid_t>,
        frontGroup: AppGroup?
    ) -> Set<pid_t> {
        let hasEfficiencyCluster = strategy.supportsEfficiencyCluster
        let excluded = neverDemote
        let frontPids = Set(frontGroup?.pids ?? [])
        var protected = Set<pid_t>()

        func shouldProtect(
            id: String?,
            bundlePath: String?,
            pids: [pid_t],
            producesAudio: Bool
        ) -> Bool {
            if let id, excluded.contains(id) { return true }
            if Exemptions.isInputMethod(bundlePath: bundlePath) { return true }
            let isCall = Exemptions.isCallApp(bundleIdentifier: id)
            if !hasEfficiencyCluster && isCall { return true }
            guard producesAudio else { return false }
            if !hasEfficiencyCluster || isCall { return true }
            // Frontmost audio/video playback stays at normal priority so rendering never stutters.
            return pids.contains { frontPids.contains($0) }
        }

        for entry in cachedEntries {
            if shouldProtect(
                id: entry.bundleIdentifier,
                bundlePath: entry.bundlePath,
                pids: [entry.pid],
                producesAudio: audioPids.contains(entry.pid)
            ) {
                protected.insert(entry.pid)
            }
        }
        for group in cachedGroups {
            if shouldProtect(
                id: group.bundleIdentifier,
                bundlePath: group.bundlePath,
                pids: group.pids,
                producesAudio: !audioPids.isDisjoint(with: group.pids)
            ) {
                protected.formUnion(group.pids)
            }
        }
        return protected
    }

    /// Restores normal priority for already-clamped processes that just became protected (for
    /// example an app that started playing audio). Keeps the demotion record for crash recovery
    /// and retries on the next tick if `setpriority(…, 0)` has not taken effect yet.
    private func releaseClampsLocked(_ pids: Set<pid_t>) {
        let targets = clampedPids.intersection(pids)
        guard !targets.isEmpty else { return }
        var released = Set<pid_t>()
        for pid in targets {
            _ = runtime.setBackground(pid, false)
            if let demotedAt = records[pid]?.demotedAt {
                restoredParents[pid] = demotedAt...max(demotedAt, Self.nowMicros())
            }
            if let current = runtime.priority(pid), current <= EcoSys.backgroundPriorityCeiling {
                continue
            }
            if var record = records[pid] {
                record.demotedAt = nil
                records[pid] = record
            }
            released.insert(pid)
        }
        clampedPids.subtract(released)
        if !released.isEmpty { _ = saveRecordsLocked() }
    }

    /// Demotes every manageable process that is not already background and not already clamped.
    private func clampAllManageableLocked(protecting protected: Set<pid_t> = []) {
        var targets: [pid_t] = []
        for entry in manageableEntriesLocked() {
            let pid = entry.pid
            if protected.contains(pid) { continue }
            if clampedPids.contains(pid) || originalBackgroundPids.contains(pid) { continue }
            if let current = runtime.priority(pid), current <= EcoSys.backgroundPriorityCeiling {
                // Already at background priority before EcoCore touched it — leave it alone so
                // restore never promotes it above its original scheduling state. A process we
                // failed to restore earlier is not "original" and must stay reported.
                if !pendingRestoreCheck.contains(pid) { originalBackgroundPids.insert(pid) }
                continue
            }
            targets.append(pid)
        }
        for pid in recordLocked(targets, demoting: true) where runtime.setBackground(pid, true) {
            clampedPids.insert(pid)
            pendingRestoreCheck.remove(pid)
        }
    }

    /// Children of a demoted process are born in the background. Claims those that inherited the
    /// state from us (protected ones included: they are only ever restored, never demoted or
    /// frozen on their own account) so that they are restored too. Returns the new pids.
    @discardableResult
    private func adoptInheritedLocked(_ entries: [ProcessEntry]) -> [pid_t] {
        guard !clampedPids.isEmpty || !restoredParents.isEmpty else { return [] }
        let parents = Dictionary(entries.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { first, _ in first })
        let adopted = entries.filter { entry in
            !clampedPids.contains(entry.pid)
                && !originalBackgroundPids.contains(entry.pid)
                && !pendingRestoreCheck.contains(entry.pid)
                && isBackgroundLocked(entry.pid)
                && (restoredParents[entry.pid] != nil || inheritedFromUsLocked(entry.pid, parents))
        }.map(\.pid)
        let recorded = recordLocked(adopted, demoting: true, inherited: true)
        clampedPids.formUnion(recorded)
        return recorded
    }

    private func isBackgroundLocked(_ pid: pid_t) -> Bool {
        runtime.priority(pid).map { $0 <= EcoSys.backgroundPriorityCeiling } ?? false
    }

    /// Walks up through background ancestors to the first one whose state is known.
    private func inheritedFromUsLocked(_ pid: pid_t, _ parents: [pid_t: pid_t]) -> Bool {
        var child = pid
        for _ in 0..<64 {
            guard let parent = parents[child] ?? runtime.parent(child), parent > 1 else { return false }
            let wasRestored = restoredParents[parent]
            if wasRestored != nil || clampedPids.contains(parent) {
                guard let start = runtime.startTime(child) else { return false }
                if let wasRestored, wasRestored.contains(start) { return true }
                guard clampedPids.contains(parent),
                      let demotedAt = records[parent]?.demotedAt else { return false }
                return start >= demotedAt
            }
            // A native background or normal-priority parent cannot have passed our state on. The
            // priority of other users' processes is unreadable; look past those.
            if originalBackgroundPids.contains(parent) { return false }
            if runtime.priority(parent) != nil, !isBackgroundLocked(parent) { return false }
            child = parent
        }
        return false
    }

    private func undoDemotionLocked(_ pids: some Sequence<pid_t>) {
        for pid in pids {
            _ = runtime.setBackground(pid, false)
            if let demotedAt = records[pid]?.demotedAt {
                restoredParents[pid] = demotedAt...max(demotedAt, Self.nowMicros())
            }
        }
    }

    /// Finds and restores processes whose background state surfaced after the restore.
    private func sweepLateChildrenLocked() {
        lateSweepsLeft -= 1
        let late = adoptInheritedLocked(scanOwnedLocked())
        undoDemotionLocked(late)
        clampedPids.subtract(late)
        pendingRestoreCheck.formUnion(late)
        if lateSweepsLeft == 0 { restoredParents.removeAll() }
    }

    private func scanOwnedLocked() -> [ProcessEntry] {
        runtime.scan().filter { $0.uid == myUID }
    }

    // MARK: - Mode 1: efficiency cores only

    private func applyEfficiencyLocked() {
        let audio = runtime.audioActive()
        let audioPids = audio ? runtime.audioActivePids() : []
        let preciseAudio = audio && !audioPids.isEmpty
        audioActive = audio

        if audio && !preciseAudio {
            // No per-process attribution: keep every priority untouched while audio plays so a
            // realtime audio producer can never be left at background QoS (especially on Intel).
            releaseClampsLocked(clampedPids)
            publishStatusLocked(
                frontmostName: nil,
                isThrottling: false,
                audioPaused: true,
                audioGlobalPause: true
            )
            return
        }

        let frontGroup = resolveFrontmostLocked().group
        let protected = protectedFromDemotionLocked(audioPids: audioPids, frontGroup: frontGroup)
        releaseClampsLocked(protected)
        clampAllManageableLocked(protecting: protected)
        publishStatusLocked(
            frontmostName: nil,
            isThrottling: false,
            audioPaused: audio && !protected.isEmpty,
            audioGlobalPause: false
        )
    }

    // MARK: - Mode 2: extreme (freeze background + throttle foreground to one core)

    private func applyExtremeLocked() {
        // 1. Resolve the frontmost app first. While our own panel is frontmost, keep the previous app.
        let frontInfo = resolveFrontmostLocked()
        let front = frontInfo.app
        let frontGroup = frontInfo.group

        // 2. Audio handling.
        //    Precise mode (macOS 14.4+ HAL process objects): app groups actually producing audio
        //    output or microphone input are protected from freezing, and an audio-producing / call
        //    foreground is exempt from the one-core throttle. Demotion depends on the machine (see
        //    `protectedFromDemotionLocked`).
        //    Fallback (no attribution): pause demotion, freezing and throttling while audio plays.
        let audio = runtime.audioActive()
        let audioPids = audio ? runtime.audioActivePids() : []
        let preciseAudio = audio && !audioPids.isEmpty
        audioActive = audio

        if audio && !preciseAudio {
            releaseAllFrozenLocked()
            releaseThrottleStopsLocked()
            releaseClampsLocked(clampedPids)
            resetThrottleStateLocked()
            lastForegroundGroupID = nil
            publishStatusLocked(
                frontmostName: lastFrontmost?.name,
                isThrottling: false,
                audioPaused: true,
                audioGlobalPause: true
            )
            return
        }

        // 3. Everything manageable runs on the efficiency cluster, except the protection set
        //    (never-demote apps, input methods, Intel realtime audio, active calls and frontmost
        //    audio/video playback on Apple Silicon).
        let protected = protectedFromDemotionLocked(audioPids: audioPids, frontGroup: frontGroup)
        releaseClampsLocked(protected)
        clampAllManageableLocked(protecting: protected)

        // 4. Unfreeze the frontmost group immediately.
        if let frontGroup, let frozen = frozenGroups.removeValue(forKey: frontGroup.id) {
            for pid in frozen.pids { runtime.signal(pid, SIGCONT) }
            throttleStoppedPids.subtract(frozen.pids)
        }

        // 5. Foreground changed → drop throttle debt and release throttle stops.
        if frontGroup?.id != lastForegroundGroupID {
            releaseThrottleStopsLocked()
            resetThrottleStateLocked()
            lastForegroundGroupID = frontGroup?.id
        }

        // 6. Freeze background app groups with a heartbeat pulse so they can still activate.
        let pulseEvery = max(1, Int((strategy.heartbeatPeriod / activeInterval).rounded()))
        let pulseTicks = max(1, Int((strategy.heartbeatPulse / activeInterval).rounded()))
        let pulsing = tickIndex % pulseEvery < pulseTicks
        let whitelist = Set(config.freezeWhitelistBundleIDs)

        func isAudioProducer(_ group: AppGroup) -> Bool {
            preciseAudio && !audioPids.isDisjoint(with: group.pids)
        }

        for group in cachedGroups where group.isApplication {
            if let frontGroup, group.id == frontGroup.id { continue }
            if isExemptFromFreeze(group, whitelist: whitelist) { continue }
            if isAudioProducer(group) { continue }

            if var frozen = frozenGroups[group.id] {
                let newPids = recordLocked(group.pids.filter { !frozen.pids.contains($0) }, demoting: false)
                if !newPids.isEmpty {
                    for pid in newPids { runtime.signal(pid, frozen.runningPulse ? SIGCONT : SIGSTOP) }
                    frozen.pids.append(contentsOf: newPids)
                    frozenGroups[group.id] = frozen
                }
                if pulsing && !frozen.runningPulse {
                    for pid in frozen.pids { runtime.signal(pid, SIGCONT) }
                    frozen.runningPulse = true
                    frozenGroups[group.id] = frozen
                } else if !pulsing && frozen.runningPulse {
                    for pid in frozen.pids { runtime.signal(pid, SIGSTOP) }
                    frozen.runningPulse = false
                    frozenGroups[group.id] = frozen
                }
            } else {
                let pids = recordLocked(group.pids, demoting: false)
                if pids.isEmpty { continue }
                for pid in pids { runtime.signal(pid, SIGSTOP) }
                frozenGroups[group.id] = FrozenGroup(pids: pids, runningPulse: false)
            }
        }

        // 7. Release groups that disappeared, became exempt, became frontmost, or started audio.
        for id in Array(frozenGroups.keys) {
            let group = cachedGroups.first { $0.id == id }
            let isFront = frontGroup?.id == id
            let isExempt = group.map { isExemptFromFreeze($0, whitelist: whitelist) || isAudioProducer($0) } ?? true
            if group == nil || isFront || isExempt {
                if let frozen = frozenGroups.removeValue(forKey: id) {
                    for pid in frozen.pids { runtime.signal(pid, SIGCONT) }
                }
            }
        }

        // 8. Throttle the frontmost group to one CPU core's worth of CPU time.
        //    Audio/microphone-producing foreground apps (which covers active calls) are never
        //    throttled; idle meeting windows are throttled like any other app.
        let nowMs = runtime.monotonicMs()
        let elapsedMs = lastTickMs.map { max(0, nowMs - $0) } ?? 0
        lastTickMs = nowMs
        var isThrottling = false
        let frontProducesAudio = preciseAudio && frontGroup.map { isAudioProducer($0) } ?? false
        let frontProtected = frontProducesAudio

        if frontProtected {
            lastCPUTime = [:]
            releaseThrottleStopsLocked()
            throttleModel.reset()
        } else if let frontGroup {
            var currentTimes: [pid_t: UInt64] = [:]
            var deltaNs: UInt64 = 0
            for pid in frontGroup.pids {
                if let time = runtime.cpuTimeNs(pid) {
                    currentTimes[pid] = time
                    if let old = lastCPUTime[pid], time >= old {
                        deltaNs += time - old
                    }
                }
            }
            lastCPUTime = currentTimes

            if elapsedMs > 0 {
                let shouldStop = throttleModel.tick(
                    cpuDeltaMs: Double(deltaNs) / 1_000_000.0,
                    elapsedMs: elapsedMs
                )
                if shouldStop {
                    let running = frontGroup.pids.filter { !throttleStoppedPids.contains($0) }
                    for pid in recordLocked(running, demoting: false) {
                        runtime.signal(pid, SIGSTOP)
                        throttleStoppedPids.insert(pid)
                    }
                    isThrottling = !throttleStoppedPids.isEmpty
                } else {
                    releaseThrottleStopsLocked()
                }
            } else if !throttleStoppedPids.isEmpty {
                isThrottling = true
            }
        } else {
            lastCPUTime = [:]
            releaseThrottleStopsLocked()
            throttleModel.reset()
        }

        publishStatusLocked(
            frontmostName: front?.name,
            isThrottling: isThrottling,
            audioPaused: frontProtected,
            audioGlobalPause: false
        )
    }

    private func resolveFrontGroupLocked(_ front: FrontmostApp?) -> AppGroup? {
        guard let front else { return nil }
        if let bundlePath = front.bundlePath,
           let match = cachedGroups.first(where: { $0.bundlePath == bundlePath }) {
            return match
        }
        return cachedGroups.first { $0.pids.contains(front.pid) }
    }

    /// Resolves the real foreground app (ignoring EcoCore's own panel) and its app group.
    private func resolveFrontmostLocked() -> (app: FrontmostApp?, group: AppGroup?) {
        var front = runtime.frontmost()
        if let candidate = front, candidate.pid == selfPID, let previous = lastFrontmost {
            front = previous
        }
        if let front { lastFrontmost = front }
        return (front, resolveFrontGroupLocked(front))
    }

    private func isExemptFromFreeze(_ group: AppGroup, whitelist: Set<String>) -> Bool {
        if let id = group.bundleIdentifier, whitelist.contains(id) { return true }
        if Exemptions.isTerminal(bundleIdentifier: group.bundleIdentifier, displayName: group.displayName) {
            return true
        }
        // Call/meeting apps are no longer exempt statically: they are protected while audio or
        // microphone IO is active (`isAudioProducer`) and managed normally when merely idle.
        if Exemptions.isInputMethod(bundlePath: group.bundlePath) { return true }
        return false
    }

    private func releaseThrottleStopsLocked() {
        for pid in throttleStoppedPids { runtime.signal(pid, SIGCONT) }
        throttleStoppedPids.removeAll()
    }

    private func releaseAllFrozenLocked() {
        for frozen in frozenGroups.values {
            for pid in frozen.pids { runtime.signal(pid, SIGCONT) }
        }
        frozenGroups.removeAll()
    }

    private func resetThrottleStateLocked() {
        throttleModel = CoreThrottleModel(
            cores: strategy.foregroundBudgetCores,
            maxDebtMs: strategy.maxDebtMs
        )
        lastCPUTime = [:]
        lastTickMs = runtime.monotonicMs()
    }

    /// Signals everything awake, clears priorities, and returns with `pendingRestoreCheck`
    /// populated for verification. Never touches processes that were already background.
    @discardableResult
    private func restoreEverythingLocked() -> Int {
        // Children born since the last scan.
        if !clampedPids.isEmpty { adoptInheritedLocked(scanOwnedLocked()) }
        var touched = clampedPids
        for frozen in frozenGroups.values { touched.formUnion(frozen.pids) }
        touched.formUnion(throttleStoppedPids)
        touched.formUnion(pendingRestoreCheck)

        releaseAllFrozenLocked()
        releaseThrottleStopsLocked()
        undoDemotionLocked(clampedPids)
        // Children forked before their parent was restored. Repeat until a scan finds none; the
        // late sweeps catch forks that were still in flight.
        for _ in 0..<5 where !clampedPids.isEmpty {
            let late = adoptInheritedLocked(scanOwnedLocked())
            if late.isEmpty { break }
            undoDemotionLocked(late)
            touched.formUnion(late)
        }
        if clampedPids.contains(where: { records[$0] != nil }) {
            lateSweepsLeft = max(5, Int(1.0 / tickInterval))
        }
        clampedPids.removeAll()

        var watch = Set<pid_t>()
        for pid in touched where !originalBackgroundPids.contains(pid) {
            if runtime.alive(pid) { watch.insert(pid) }
        }
        originalBackgroundPids.removeAll()
        pendingRestoreCheck = watch
        restoreAttempts = 0
        records = records.filter { watch.contains($0.key) }

        resetThrottleStateLocked()
        lastForegroundGroupID = nil
        lastTickMs = nil
        return verifyRestoreLocked()
    }

    /// Verifies every pending pid is above background priority. If one is still background
    /// (for example because setpriority raced with a fork/exec), retries and keeps it pending.
    @discardableResult
    private func verifyRestoreLocked() -> Int {
        restoreAttempts += 1
        for pid in Array(pendingRestoreCheck) {
            let isReused = records[pid].map { runtime.startTime(pid) != $0.startTime } ?? false
            if isReused || !runtime.alive(pid) {
                settleLocked(pid)
                continue
            }
            guard let current = runtime.priority(pid) else {
                // Priority readback unavailable (e.g. test doubles) — cannot verify further.
                settleLocked(pid)
                continue
            }
            if current <= EcoSys.backgroundPriorityCeiling {
                if restoreAttempts > maxRestoreAttempts { continue }
                undoDemotionLocked([pid])
                // Children forked since the previous attempt inherited the state as well.
                if records[pid]?.demotedAt != nil { lateSweepsLeft = max(lateSweepsLeft, 5) }
                if let after = runtime.priority(pid), after <= EcoSys.backgroundPriorityCeiling {
                    continue
                }
            }
            settleLocked(pid)
        }
        _ = saveRecordsLocked()
        return pendingRestoreCheck.count
    }

    private func settleLocked(_ pid: pid_t) {
        pendingRestoreCheck.remove(pid)
        // A new mode may already hold this process again; then its record is still needed.
        let isHeld = clampedPids.contains(pid) || throttleStoppedPids.contains(pid)
            || frozenGroups.values.contains { $0.pids.contains(pid) }
        if !isHeld { records.removeValue(forKey: pid) }
    }
}