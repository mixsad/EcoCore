import XCTest
import Darwin
@testable import EcoCoreKit

private final class FakeWorld: @unchecked Sendable {
    private let lock = NSLock()
    private var _entries: [ProcessEntry] = []
    private var _groups: [AppGroup] = []
    private var _frontmost: FrontmostApp?
    private var _audioActive = false
    private var _audioPids: Set<pid_t> = []
    private var _demoted: Set<pid_t> = []
    private var _demoteCalls: [(pid: pid_t, background: Bool)] = []
    private var _signals: [(pid: pid_t, sig: Int32)] = []
    private var _alive: Set<pid_t> = []
    private var _nowMs: Double = 0
    private var _cpuTimes: [pid_t: UInt64] = [:]
    private var _priorities: [pid_t: Int32] = [:]
    private var _stalePriorityReads: [pid_t: Int] = [:]

    var entries: [ProcessEntry] {
        lock.lock(); defer { lock.unlock() }; return _entries
    }
    var groups: [AppGroup] {
        lock.lock(); defer { lock.unlock() }; return _groups
    }
    var frontmost: FrontmostApp? {
        lock.lock(); defer { lock.unlock() }; return _frontmost
    }
    var audioActive: Bool {
        lock.lock(); defer { lock.unlock() }; return _audioActive
    }
    var audioPids: Set<pid_t> {
        lock.lock(); defer { lock.unlock() }; return _audioPids
    }

    func configure(
        entries: [ProcessEntry],
        groups: [AppGroup],
        frontmost: FrontmostApp?,
        alive: Set<pid_t>,
        priorities: [pid_t: Int32] = [:]
    ) {
        lock.lock(); defer { lock.unlock() }
        _entries = entries
        _groups = groups
        _frontmost = frontmost
        _alive = alive
        _priorities = priorities
    }

    func setFrontmost(_ front: FrontmostApp?) {
        lock.lock(); _frontmost = front; lock.unlock()
    }

    func setAudio(_ active: Bool, pids: Set<pid_t> = []) {
        lock.lock(); _audioActive = active; _audioPids = pids; lock.unlock()
    }

    func advance(ms: Double) {
        lock.lock(); _nowMs += ms; lock.unlock()
    }

    func setCPUTime(_ pid: pid_t, ns: UInt64) {
        lock.lock(); _cpuTimes[pid] = ns; lock.unlock()
    }

    func recordDemote(_ pid: pid_t, _ background: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        _demoteCalls.append((pid, background))
        if background {
            _demoted.insert(pid)
            _priorities[pid] = 4
        } else {
            _demoted.remove(pid)
            _priorities[pid] = 31
        }
        return true
    }

    func recordSignal(_ pid: pid_t, _ sig: Int32) {
        lock.lock(); _signals.append((pid, sig)); lock.unlock()
    }

    func isAlive(_ pid: pid_t) -> Bool {
        lock.lock(); defer { lock.unlock() }; return _alive.contains(pid)
    }

    func cpuTime(_ pid: pid_t) -> UInt64? {
        lock.lock(); defer { lock.unlock() }; return _cpuTimes[pid]
    }

    func monotonicMs() -> Double {
        lock.lock(); defer { lock.unlock() }; return _nowMs
    }

    /// Reading priority consumes stale reads first to simulate a racing fork/exec.
    func priority(_ pid: pid_t) -> Int32? {
        lock.lock(); defer { lock.unlock() }
        if var stale = _stalePriorityReads[pid], stale > 0 {
            stale -= 1
            _stalePriorityReads[pid] = stale
            return 4
        }
        return _priorities[pid]
    }

    func currentPriority(_ pid: pid_t) -> Int32? {
        lock.lock(); defer { lock.unlock() }
        return _priorities[pid]
    }

    func makePriorityStale(_ pid: pid_t, reads: Int) {
        lock.lock(); _stalePriorityReads[pid] = reads; lock.unlock()
    }

    var demotedPids: Set<pid_t> {
        lock.lock(); defer { lock.unlock() }; return _demoted
    }

    var demoteCalls: [(pid: pid_t, background: Bool)] {
        lock.lock(); defer { lock.unlock() }; return _demoteCalls
    }

    func signals(for pid: pid_t) -> [Int32] {
        lock.lock(); defer { lock.unlock() }; return _signals.filter { $0.pid == pid }.map(\.sig)
    }

    func isBackgroundPriority(_ pid: pid_t) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (_priorities[pid] ?? 31) <= 4
    }

    func makeRuntime() -> EngineRuntime {
        EngineRuntime(
            scan: { [self] in entries },
            makeGroups: { [self] _ in groups },
            frontmost: { [self] in frontmost },
            audioActive: { [self] in audioActive },
            setBackground: { [self] pid, background in recordDemote(pid, background) },
            signal: { [self] pid, sig in recordSignal(pid, sig) },
            alive: { [self] pid in isAlive(pid) },
            cpuTimeNs: { [self] pid in cpuTime(pid) },
            monotonicMs: { [self] in monotonicMs() },
            priority: { [self] pid in priority(pid) },
            audioActivePids: { [self] in audioPids }
        )
    }
}

final class ModeControllerTests: XCTestCase {
    private func makeEntry(
        pid: pid_t,
        name: String,
        bundlePath: String,
        bundleID: String,
        isProtected: Bool = false
    ) -> ProcessEntry {
        ProcessEntry(
            pid: pid,
            ppid: 1,
            uid: getuid(),
            path: "\(bundlePath)/Contents/MacOS/\(name)",
            name: name,
            bundlePath: bundlePath,
            bundleIdentifier: bundleID,
            displayName: name,
            isSystemPath: false,
            isProtected: isProtected
        )
    }

    private func makeGroup(_ path: String, id: String, name: String, pids: [pid_t]) -> AppGroup {
        AppGroup(id: path, bundlePath: path, bundleIdentifier: id, displayName: name, pids: pids)
    }

    private func waitUntil(_ timeout: TimeInterval = 3.0, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(8_000)
        }
        return condition()
    }

    private func fastStrategy() -> StrategyProfile {
        StrategyProfile(
            name: "测试策略",
            performanceCores: 8,
            efficiencyCores: 2,
            supportsEfficiencyCluster: true,
            foregroundBudgetCores: 1.0,
            maxDebtMs: 800,
            scanInterval: 0.4,
            heartbeatPeriod: 0.6,
            heartbeatPulse: 0.1,
            efficiencyNote: "",
            extremeNote: "",
            recommendation: ""
        )
    }

    private func fastIntelStrategy() -> StrategyProfile {
        StrategyProfile(
            name: "Intel 测试策略",
            performanceCores: 8,
            efficiencyCores: 0,
            supportsEfficiencyCluster: false,
            foregroundBudgetCores: 1.0,
            maxDebtMs: 800,
            scanInterval: 0.4,
            heartbeatPeriod: 0.6,
            heartbeatPulse: 0.1,
            efficiencyNote: "",
            extremeNote: "",
            recommendation: ""
        )
    }

    func testEfficiencyModeDemotesManageableProcessesAndRestoresOnOff() {
        let world = FakeWorld()
        let managed = makeEntry(pid: 100, name: "Alpha", bundlePath: "/Applications/Alpha.app", bundleID: "com.test.alpha")
        let cli = ProcessEntry(
            pid: 200, ppid: 1, uid: getuid(), path: "/usr/local/bin/tool", name: "tool",
            bundlePath: nil, bundleIdentifier: nil, displayName: "tool", isSystemPath: false, isProtected: false
        )
        let protected = makeEntry(pid: 50, name: "Finder", bundlePath: "/System/Library/CoreServices/Finder.app", bundleID: "com.apple.finder", isProtected: true)
        world.configure(
            entries: [managed, cli, protected],
            groups: [makeGroup("/Applications/Alpha.app", id: "com.test.alpha", name: "Alpha", pids: [100])],
            frontmost: nil,
            alive: [50, 100, 200]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 2 })
        XCTAssertEqual(world.demotedPids, [100, 200])
        XCTAssertFalse(world.demotedPids.contains(50), "protected processes must never be demoted")
        XCTAssertEqual(controller.status.frozenGroupCount, 0)

        controller.setMode(.off)
        XCTAssertEqual(controller.status.mode, .off, "switching off must complete synchronously")
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertFalse(world.isBackgroundPriority(100))
        XCTAssertFalse(world.isBackgroundPriority(200))
        XCTAssertTrue(world.demoteCalls.contains { $0.pid == 100 && $0.background == false })
        XCTAssertTrue(world.demoteCalls.contains { $0.pid == 200 && $0.background == false })
    }

    func testSetModeOffIsSynchronousAndVerifiedImmediately() {
        let world = FakeWorld()
        let a = makeEntry(pid: 110, name: "Alpha", bundlePath: "/Applications/Alpha.app", bundleID: "com.test.alpha")
        let b = makeEntry(pid: 111, name: "Beta", bundlePath: "/Applications/Beta.app", bundleID: "com.test.beta")
        world.configure(
            entries: [a, b],
            groups: [
                makeGroup("/Applications/Alpha.app", id: "com.test.alpha", name: "Alpha", pids: [110]),
                makeGroup("/Applications/Beta.app", id: "com.test.beta", name: "Beta", pids: [111])
            ],
            frontmost: nil,
            alive: [110, 111],
            priorities: [110: 31, 111: 31]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 2 })
        XCTAssertTrue(world.isBackgroundPriority(110))
        XCTAssertTrue(world.isBackgroundPriority(111))

        controller.setMode(.off)
        // No waitUntil here: the contract is that off is already complete on return.
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertEqual(controller.status.residualProcessCount, 0)
        XCTAssertEqual(controller.status.managedProcessCount, 0)
        XCTAssertFalse(world.isBackgroundPriority(110))
        XCTAssertFalse(world.isBackgroundPriority(111))
    }

    func testAlreadyBackgroundProcessIsNeverTouchedOrPromoted() {
        let world = FakeWorld()
        let nativeBg = makeEntry(pid: 800, name: "NativeBG", bundlePath: "/Applications/NativeBG.app", bundleID: "com.test.nativebg")
        let normal = makeEntry(pid: 801, name: "Normal", bundlePath: "/Applications/Normal.app", bundleID: "com.test.normal")
        world.configure(
            entries: [nativeBg, normal],
            groups: [],
            frontmost: nil,
            alive: [800, 801],
            priorities: [800: 4, 801: 31]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 1 })
        XCTAssertEqual(controller.status.managedProcessCount, 1)
        XCTAssertEqual(world.currentPriority(800), 4)
        XCTAssertEqual(world.currentPriority(801), 4)
        XCTAssertFalse(world.demoteCalls.contains { $0.pid == 800 }, "already-background processes are not called at all")

        controller.setMode(.off)
        XCTAssertEqual(world.currentPriority(800), 4, "a process that was already background before EcoCore must stay background")
        XCTAssertEqual(world.currentPriority(801), 31)
        XCTAssertTrue(controller.status.lastRestoreClean)
    }

    func testResidualRestoreIsRetriedUntilClean() {
        let world = FakeWorld()
        let app = makeEntry(pid: 810, name: "Gamma", bundlePath: "/Applications/Gamma.app", bundleID: "com.test.gamma")
        world.configure(
            entries: [app],
            groups: [makeGroup("/Applications/Gamma.app", id: "com.test.gamma", name: "Gamma", pids: [810])],
            frontmost: nil,
            alive: [810],
            priorities: [810: 31]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 1 })

        // Simulate a priority readback that lags for two reads right after restore.
        world.makePriorityStale(810, reads: 2)
        controller.setMode(.off)
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertFalse(controller.status.lastRestoreClean, "residual must be reported instead of silently claiming success")
        XCTAssertEqual(controller.status.residualProcessCount, 1)
        XCTAssertEqual(world.currentPriority(810), 31)

        // The verification timer keeps retrying in off state until the readback catches up.
        XCTAssertTrue(waitUntil(1.5) { controller.status.lastRestoreClean && controller.status.residualProcessCount == 0 })
    }

    func testQuickEfficiencyThenOffLeavesNoBackgroundState() {
        let world = FakeWorld()
        let app = makeEntry(pid: 820, name: "Delta", bundlePath: "/Applications/Delta.app", bundleID: "com.test.delta")
        world.configure(
            entries: [app],
            groups: [],
            frontmost: nil,
            alive: [820],
            priorities: [820: 31]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        controller.setMode(.off)
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertEqual(world.currentPriority(820), 31)
        usleep(150_000)
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertEqual(world.currentPriority(820), 31)
        XCTAssertTrue(world.demotedPids.isEmpty)
    }

    func testExtremeModeFreezesBackgroundAppAndThrottlesFrontApp() {
        let world = FakeWorld()
        let frontPath = "/Applications/Front.app"
        let backPath = "/Applications/Back.app"
        let terminalPath = "/Applications/Utilities/Terminal.app"
        let entries = [
            makeEntry(pid: 300, name: "Front", bundlePath: frontPath, bundleID: "com.test.front"),
            makeEntry(pid: 400, name: "Back", bundlePath: backPath, bundleID: "com.test.back"),
            makeEntry(pid: 500, name: "Terminal", bundlePath: terminalPath, bundleID: "com.apple.Terminal"),
            makeEntry(pid: 50, name: "Finder", bundlePath: "/System/Library/CoreServices/Finder.app", bundleID: "com.apple.finder", isProtected: true)
        ]
        let groups = [
            makeGroup(frontPath, id: "com.test.front", name: "Front", pids: [300]),
            makeGroup(backPath, id: "com.test.back", name: "Back", pids: [400]),
            makeGroup(terminalPath, id: "com.apple.Terminal", name: "Terminal", pids: [500])
        ]
        world.configure(
            entries: entries,
            groups: groups,
            frontmost: FrontmostApp(bundlePath: frontPath, pid: 300, name: "Front"),
            alive: [50, 300, 400, 500]
        )
        world.setCPUTime(300, ns: 1_000_000_000)

        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { controller.status.mode == .extreme && controller.status.frozenGroupCount == 1 })
        XCTAssertEqual(world.demotedPids, [300, 400, 500], "protected Finder stays untouched; Terminal is only exempt from freezing")
        XCTAssertFalse(world.signals(for: 500).contains(SIGSTOP), "terminals must never be frozen")
        XCTAssertFalse(world.signals(for: 50).contains(SIGSTOP))

        // Back app got frozen; Front (frontmost) did not.
        XCTAssertTrue(waitUntil { world.signals(for: 400).contains(SIGSTOP) })
        XCTAssertFalse(world.signals(for: 300).contains(SIGSTOP), "frontmost app is throttled, not frozen")

        // Run the front app at 4 cores worth of CPU: 80 ms CPU over 20 ms wall time.
        world.advance(ms: 20)
        world.setCPUTime(300, ns: 1_080_000_000)
        XCTAssertTrue(waitUntil { controller.status.isThrottling })
        XCTAssertTrue(world.signals(for: 300).contains(SIGSTOP), "over-budget foreground must be suspended")
        XCTAssertEqual(world.signals(for: 300).last, SIGSTOP)

        // Audio starts → engine must release the throttle stop and all frozen apps.
        world.setAudio(true)
        XCTAssertTrue(waitUntil { controller.status.isAudioPaused })
        XCTAssertTrue(controller.status.isAudioGlobalPause, "without per-process attribution the engine pauses globally")
        XCTAssertEqual(controller.status.frozenGroupCount, 0)
        XCTAssertFalse(controller.status.isThrottling)
        XCTAssertTrue(world.demotedPids.isEmpty, "global audio pause also clears background priorities")
        XCTAssertEqual(world.signals(for: 300).last, SIGCONT, "throttled front app must resume for audio")
        XCTAssertEqual(world.signals(for: 400).last, SIGCONT, "frozen background app must resume for audio")

        // Audio ends → background app gets frozen again.
        world.setAudio(false)
        XCTAssertTrue(waitUntil { !controller.status.isAudioPaused && controller.status.frozenGroupCount == 1 })
        XCTAssertEqual(controller.status.frozenGroupCount, 1)

        controller.setMode(.off)
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertEqual(controller.status.frozenGroupCount, 0)
        XCTAssertEqual(world.signals(for: 400).last, SIGCONT, "leaving extreme mode must resume frozen apps")
        XCTAssertEqual(world.signals(for: 300).last == SIGSTOP, false, "leaving extreme mode must release throttle stops")
    }

    func testPreciseAudioProtectionOnlyExemptsTheAudioProducer() {
        let world = FakeWorld()
        let frontPath = "/Applications/Front.app"
        let backPath = "/Applications/Back.app"
        let musicPath = "/Applications/Music.app"
        let otherPath = "/Applications/Other.app"
        let entries = [
            makeEntry(pid: 310, name: "Front", bundlePath: frontPath, bundleID: "com.test.front"),
            makeEntry(pid: 410, name: "Back", bundlePath: backPath, bundleID: "com.test.back"),
            makeEntry(pid: 610, name: "Music", bundlePath: musicPath, bundleID: "com.test.music"),
            makeEntry(pid: 710, name: "Other", bundlePath: otherPath, bundleID: "com.test.other")
        ]
        let groups = [
            makeGroup(frontPath, id: "com.test.front", name: "Front", pids: [310]),
            makeGroup(backPath, id: "com.test.back", name: "Back", pids: [410]),
            makeGroup(musicPath, id: "com.test.music", name: "Music", pids: [610]),
            makeGroup(otherPath, id: "com.test.other", name: "Other", pids: [710])
        ]
        world.configure(
            entries: entries,
            groups: groups,
            frontmost: FrontmostApp(bundlePath: frontPath, pid: 310, name: "Front"),
            alive: [310, 410, 610, 710]
        )
        world.setCPUTime(310, ns: 1_000_000_000)

        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        // Background Music is playing (an audio producer, not a call app). On an efficiency
        // cluster it still runs on E cores like every other app, but it is never frozen or
        // throttled; Back + Other freeze, and Front is throttled.
        world.setAudio(true, pids: [610])
        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { controller.status.mode == .extreme && controller.status.frozenGroupCount == 2 })
        XCTAssertEqual(world.demotedPids, [310, 410, 610, 710], "media playback runs on the efficiency cluster like any other app")
        XCTAssertTrue(world.isBackgroundPriority(610))
        XCTAssertFalse(world.signals(for: 610).contains(SIGSTOP), "audio producer must not be frozen")
        XCTAssertTrue(world.signals(for: 410).contains(SIGSTOP))
        XCTAssertTrue(world.signals(for: 710).contains(SIGSTOP))
        XCTAssertFalse(controller.status.isAudioPaused)
        XCTAssertFalse(controller.status.isAudioGlobalPause)

        // Foreground is not producing audio → it is still throttled.
        world.advance(ms: 20)
        world.setCPUTime(310, ns: 1_080_000_000)
        XCTAssertTrue(waitUntil { controller.status.isThrottling })

        // Audio moves to the frontmost app: frontmost playback keeps normal priority and is
        // never throttled; Music is no longer an audio producer and becomes freezable.
        world.setAudio(true, pids: [310])
        XCTAssertTrue(waitUntil {
            controller.status.isAudioPaused && !controller.status.isThrottling && controller.status.frozenGroupCount == 3
        })
        XCTAssertEqual(world.signals(for: 310).last, SIGCONT)
        XCTAssertFalse(world.isBackgroundPriority(310), "frontmost audio/video playback keeps normal priority")
        XCTAssertTrue(world.isBackgroundPriority(610))
        XCTAssertTrue(world.signals(for: 610).contains(SIGSTOP), "Music is no longer an audio producer and becomes freezable")

        // Audio stops → frontmost gets throttled again.
        world.setAudio(false)
        XCTAssertTrue(waitUntil {
            !controller.status.isAudioPaused && controller.status.frozenGroupCount == 3 && controller.status.managedProcessCount == 4
        })
        world.advance(ms: 20)
        world.setCPUTime(310, ns: 1_160_000_000)
        XCTAssertTrue(waitUntil { controller.status.isThrottling })
        XCTAssertTrue(world.isBackgroundPriority(310))

        controller.setMode(.off)
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertFalse(world.isBackgroundPriority(310))
        XCTAssertFalse(world.isBackgroundPriority(410))
        XCTAssertFalse(world.isBackgroundPriority(610))
        XCTAssertFalse(world.isBackgroundPriority(710))
    }

    func testCallAppFrontmostIsNeverThrottled() {
        let world = FakeWorld()
        let zoomPath = "/Applications/zoom.us.app"
        let zoom = makeEntry(pid: 900, name: "zoom.us", bundlePath: zoomPath, bundleID: "us.zoom.xos")
        let back = makeEntry(pid: 901, name: "Back", bundlePath: "/Applications/Back.app", bundleID: "com.test.back")
        world.configure(
            entries: [zoom, back],
            groups: [
                makeGroup(zoomPath, id: "us.zoom.xos", name: "zoom.us", pids: [900]),
                makeGroup("/Applications/Back.app", id: "com.test.back", name: "Back", pids: [901])
            ],
            frontmost: FrontmostApp(bundlePath: zoomPath, pid: 900, name: "zoom.us"),
            alive: [900, 901]
        )
        world.setCPUTime(900, ns: 1_000_000_000)
        // An active call produces audio/microphone IO; that is what protects the meeting app.
        world.setAudio(true, pids: [900])
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { controller.status.mode == .extreme && controller.status.frozenGroupCount == 1 })
        XCTAssertEqual(world.demotedPids, [901], "meeting apps keep normal priority; only background apps are demoted")
        XCTAssertFalse(world.isBackgroundPriority(900))
        for i in 1...8 {
            world.advance(ms: 20)
            world.setCPUTime(900, ns: 1_000_000_000 + UInt64(i) * 80_000_000)
            usleep(25_000)
        }
        XCTAssertFalse(world.signals(for: 900).contains(SIGSTOP), "meeting app must not be throttled")
        XCTAssertFalse(controller.status.isThrottling)
        XCTAssertTrue(world.signals(for: 901).contains(SIGSTOP), "background apps still freeze during a call")
    }

    func testEfficiencyModeDemotesMediaAndProtectsOnlyActiveCall() {
        let world = FakeWorld()
        let music = makeEntry(pid: 600, name: "Music", bundlePath: "/Applications/Music.app", bundleID: "com.apple.Music")
        let zoom = makeEntry(pid: 601, name: "zoom.us", bundlePath: "/Applications/zoom.us.app", bundleID: "us.zoom.xos")
        let other = makeEntry(pid: 602, name: "Other", bundlePath: "/Applications/Other.app", bundleID: "com.test.other")
        world.configure(
            entries: [music, zoom, other],
            groups: [
                makeGroup("/Applications/Music.app", id: "com.apple.Music", name: "Music", pids: [600]),
                makeGroup("/Applications/zoom.us.app", id: "us.zoom.xos", name: "zoom.us", pids: [601]),
                makeGroup("/Applications/Other.app", id: "com.test.other", name: "Other", pids: [602])
            ],
            frontmost: nil,
            alive: [600, 601, 602]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        // Music is playing and Zoom is merely open — neither is an active call. On an efficiency
        // cluster all three apps are demoted to the E cores (media playback included).
        world.setAudio(true, pids: [600])
        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 3 })
        XCTAssertEqual(world.demotedPids, [600, 601, 602])
        XCTAssertFalse(controller.status.isAudioPaused, "media playback is demoted, not kept on P cores")

        // Zoom starts a real call: active call apps keep normal priority; music stays demoted.
        world.setAudio(true, pids: [601])
        XCTAssertTrue(waitUntil {
            controller.status.managedProcessCount == 2 && !world.isBackgroundPriority(601)
        })
        XCTAssertEqual(world.demotedPids, [600, 602])
        XCTAssertTrue(controller.status.isAudioPaused)

        // Call ends: Zoom is managed like any other app again.
        world.setAudio(false)
        XCTAssertTrue(waitUntil {
            controller.status.managedProcessCount == 3 && world.isBackgroundPriority(601)
        })
        XCTAssertEqual(world.demotedPids, [600, 601, 602])
        XCTAssertFalse(controller.status.isAudioPaused)

        controller.setMode(.off)
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertTrue(controller.status.lastRestoreClean)
    }

    func testIdleCallAppIsManagedWhileActiveCallIsProtected() {
        let world = FakeWorld()
        let wechatPath = "/Applications/WeChat.app"
        let frontPath = "/Applications/Other.app"
        let wechat = makeEntry(pid: 640, name: "WeChat", bundlePath: wechatPath, bundleID: "com.tencent.xinWeChat")
        let front = makeEntry(pid: 641, name: "Other", bundlePath: frontPath, bundleID: "com.test.other")
        world.configure(
            entries: [wechat, front],
            groups: [
                makeGroup(wechatPath, id: "com.tencent.xinWeChat", name: "WeChat", pids: [640]),
                makeGroup(frontPath, id: "com.test.other", name: "Other", pids: [641])
            ],
            frontmost: FrontmostApp(bundlePath: frontPath, pid: 641, name: "Other"),
            alive: [640, 641]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        // Idle chat app in the background: managed like any other app (demoted and freezable).
        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { controller.status.mode == .extreme && controller.status.frozenGroupCount == 1 })
        XCTAssertEqual(world.demotedPids, [640, 641])
        XCTAssertTrue(world.signals(for: 640).contains(SIGSTOP))

        // A call starts (audio output or microphone active): WeChat gets normal priority and resumes.
        world.setAudio(true, pids: [640])
        XCTAssertTrue(waitUntil { controller.status.frozenGroupCount == 0 && !world.isBackgroundPriority(640) })
        XCTAssertEqual(world.demotedPids, [641], "the app in an active call is protected; the front app stays demoted")
        XCTAssertEqual(world.signals(for: 640).last, SIGCONT)

        // Call ends: WeChat becomes a normal background app again.
        world.setAudio(false)
        XCTAssertTrue(waitUntil { controller.status.frozenGroupCount == 1 && world.isBackgroundPriority(640) })
        XCTAssertTrue(world.signals(for: 640).contains(SIGSTOP))

        controller.setMode(.off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertEqual(controller.status.frozenGroupCount, 0)
    }

    func testUnattributedAudioPausesDemotionAndReleasesPriorities() {
        let world = FakeWorld()
        let alpha = makeEntry(pid: 620, name: "Alpha", bundlePath: "/Applications/Alpha.app", bundleID: "com.test.alpha")
        let beta = makeEntry(pid: 621, name: "Beta", bundlePath: "/Applications/Beta.app", bundleID: "com.test.beta")
        world.configure(
            entries: [alpha, beta],
            groups: [
                makeGroup("/Applications/Alpha.app", id: "com.test.alpha", name: "Alpha", pids: [620]),
                makeGroup("/Applications/Beta.app", id: "com.test.beta", name: "Beta", pids: [621])
            ],
            frontmost: nil,
            alive: [620, 621]
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        // Audio already active without per-process attribution (older macOS / HAL without process
        // objects): nothing may be demoted while sound is playing.
        world.setAudio(true)
        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.isAudioGlobalPause })
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertEqual(controller.status.managedProcessCount, 0)
        XCTAssertFalse(world.isBackgroundPriority(620))
        XCTAssertFalse(world.isBackgroundPriority(621))

        // Audio stops: normal demotion resumes.
        world.setAudio(false)
        XCTAssertTrue(waitUntil { !controller.status.isAudioGlobalPause && controller.status.managedProcessCount == 2 })
        XCTAssertEqual(world.demotedPids, [620, 621])

        // Audio starts mid-run without attribution: already demoted processes are released.
        world.setAudio(true)
        XCTAssertTrue(waitUntil { controller.status.isAudioGlobalPause && controller.status.managedProcessCount == 0 })
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertFalse(world.isBackgroundPriority(620))
        XCTAssertFalse(world.isBackgroundPriority(621))

        controller.setMode(.off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertTrue(world.demotedPids.isEmpty)
    }

    func testAudioProtectionCoversWholeAppGroupIncludingHelpers() {
        let world = FakeWorld()
        let path = "/Applications/Slack.app"
        let main = makeEntry(pid: 630, name: "Slack", bundlePath: path, bundleID: "com.tinyspeck.slackmacgap")
        let helper = makeEntry(pid: 631, name: "Slack Helper", bundlePath: path, bundleID: "com.tinyspeck.slackmacgap.helper")
        let other = makeEntry(pid: 632, name: "Other", bundlePath: "/Applications/Other.app", bundleID: "com.test.other")
        world.configure(
            entries: [main, helper, other],
            groups: [
                makeGroup(path, id: "com.tinyspeck.slackmacgap", name: "Slack", pids: [630, 631]),
                makeGroup("/Applications/Other.app", id: "com.test.other", name: "Other", pids: [632])
            ],
            frontmost: nil,
            alive: [630, 631, 632]
        )
        // The HAL reports the helper PID as the audio producer; the main process belongs to the
        // same app and the app is in an active call, so the entire group keeps normal priority.
        world.setAudio(true, pids: [631])
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 1 })
        XCTAssertEqual(world.demotedPids, [632])
        XCTAssertFalse(world.isBackgroundPriority(630), "main app of the active-call group stays normal")
        XCTAssertFalse(world.isBackgroundPriority(631))
        controller.setMode(.off)
    }

    func testIntelAudioProducersAndCallAppsKeepNormalPriority() {
        let world = FakeWorld()
        let music = makeEntry(pid: 600, name: "Music", bundlePath: "/Applications/Music.app", bundleID: "com.apple.Music")
        let zoom = makeEntry(pid: 601, name: "zoom.us", bundlePath: "/Applications/zoom.us.app", bundleID: "us.zoom.xos")
        let other = makeEntry(pid: 602, name: "Other", bundlePath: "/Applications/Other.app", bundleID: "com.test.other")
        world.configure(
            entries: [music, zoom, other],
            groups: [
                makeGroup("/Applications/Music.app", id: "com.apple.Music", name: "Music", pids: [600]),
                makeGroup("/Applications/zoom.us.app", id: "us.zoom.xos", name: "zoom.us", pids: [601]),
                makeGroup("/Applications/Other.app", id: "com.test.other", name: "Other", pids: [602])
            ],
            frontmost: nil,
            alive: [600, 601, 602]
        )
        world.setAudio(true, pids: [600])
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastIntelStrategy())
        defer { controller.shutdown() }

        // Intel has no E cores: background QoS drops realtime threads, so audio producers and
        // meeting apps keep normal priority while only unrelated apps are demoted.
        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 1 })
        XCTAssertEqual(world.demotedPids, [602])
        XCTAssertFalse(world.isBackgroundPriority(600))
        XCTAssertFalse(world.isBackgroundPriority(601))
        XCTAssertTrue(world.isBackgroundPriority(602))
        XCTAssertTrue(controller.status.isAudioPaused)

        // Audio stops: music is demoted, while the static meeting app stays protected on Intel.
        world.setAudio(false)
        XCTAssertTrue(waitUntil { controller.status.managedProcessCount == 2 && world.isBackgroundPriority(600) })
        XCTAssertEqual(world.demotedPids, [600, 602])
        XCTAssertFalse(world.isBackgroundPriority(601))

        controller.setMode(.off)
        XCTAssertTrue(world.demotedPids.isEmpty)
        XCTAssertTrue(controller.status.lastRestoreClean)
    }

    func testInputMethodsAreNeverFrozenOrDemoted() {
        let world = FakeWorld()
        let paths = [
            "/Library/Input Methods/VendorIME.app",
            NSHomeDirectory() + "/Library/Input Methods/UserIME.app",
            // Same folder name elsewhere is an ordinary app.
            "/Applications/Library/Input Methods/Fake.app"
        ]
        let pids: [pid_t] = [950, 951, 952]
        world.configure(
            entries: zip(pids, paths).map { makeEntry(pid: $0, name: "App\($0)", bundlePath: $1, bundleID: "com.test.app\($0)") },
            groups: zip(pids, paths).map { makeGroup($1, id: "com.test.app\($0)", name: "App\($0)", pids: [$0]) },
            frontmost: nil,
            alive: Set(pids)
        )
        let controller = ModeController(runtime: world.makeRuntime(), config: EcoConfig(), tickInterval: 0.02, strategy: fastStrategy())
        defer { controller.shutdown() }

        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { world.signals(for: 952).contains(SIGSTOP) })
        XCTAssertFalse(world.signals(for: 950).contains(SIGSTOP), "system-wide input method must not be frozen")
        XCTAssertFalse(world.signals(for: 951).contains(SIGSTOP), "per-user input method must not be frozen")
        XCTAssertEqual(world.demotedPids, [952], "input methods keep normal priority too, so typing never lags")
        XCTAssertFalse(world.isBackgroundPriority(950))
        XCTAssertFalse(world.isBackgroundPriority(951))
        XCTAssertTrue(world.isBackgroundPriority(952))
    }

    func testNeverDemoteConfigIsHonored() {
        let world = FakeWorld()
        let app = makeEntry(pid: 700, name: "Keeper", bundlePath: "/Applications/Keeper.app", bundleID: "com.test.keeper")
        let other = makeEntry(pid: 701, name: "Other", bundlePath: "/Applications/Other.app", bundleID: "com.test.other")
        world.configure(entries: [app, other], groups: [], frontmost: nil, alive: [700, 701])
        let controller = ModeController(
            runtime: world.makeRuntime(),
            config: EcoConfig(neverDemoteBundleIDs: ["com.test.keeper"]),
            tickInterval: 0.02,
            strategy: fastStrategy()
        )
        defer { controller.shutdown() }

        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 1 })
        XCTAssertEqual(world.demotedPids, [701])
        controller.shutdown()
        XCTAssertTrue(world.demotedPids.isEmpty)
    }
}
extension ModeControllerTests {
    func testPriorityDeniedIsReportedAndRetriesBackOff() {
        let world = FakeWorld()
        let path = "/Applications/Background.app"
        let entry = makeEntry(pid: 200, name: "Background", bundlePath: path, bundleID: "test.bg")
        world.configure(entries: [entry], groups: [], frontmost: nil, alive: [200])
        var runtime = world.makeRuntime()
        let calls = Counter()
        runtime.setBackground = { _, _ in calls.add(); return false }
        let engine = ModeController(runtime: runtime, config: EcoConfig(), strategy: fastStrategy())
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(waitUntil { engine.status.failedDemotionCount == 1 })
        XCTAssertEqual(engine.status.managedProcessCount, 0)
        let previous = engine.status.lastUpdated
        world.advance(ms: 2000)
        engine.refreshNow()
        XCTAssertTrue(waitUntil { engine.status.lastUpdated > previous })
        XCTAssertEqual(calls.value, 1)
        world.advance(ms: 30_000)
        engine.refreshNow()
        XCTAssertTrue(waitUntil { calls.value == 2 })
        engine.setMode(.off)
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(engine.status.failedDemotionCount, 0)
    }

    func testLostPriorityIsReappliedAndFailedStopIsNotCounted() {
        let world = FakeWorld()
        let path = "/Applications/Background.app"
        let entry = makeEntry(pid: 201, name: "Background", bundlePath: path, bundleID: "test.bg")
        let group = makeGroup(path, id: "test.bg", name: "Background", pids: [201])
        world.configure(entries: [entry], groups: [group], frontmost: nil, alive: [201])
        var runtime = world.makeRuntime()
        runtime.deliverSignal = { _, _ in false }
        let engine = ModeController(runtime: runtime, config: EcoConfig(), strategy: fastStrategy())
        defer { engine.shutdown() }
        engine.setMode(.extreme)
        XCTAssertTrue(waitUntil { engine.status.managedProcessCount == 1 })
        XCTAssertEqual(engine.status.frozenGroupCount, 0)
        _ = world.recordDemote(201, false)
        engine.refreshNow()
        XCTAssertTrue(waitUntil { world.demotedPids == [201] })
        engine.setMode(.off)
        XCTAssertTrue(world.demotedPids.isEmpty)
    }
}
