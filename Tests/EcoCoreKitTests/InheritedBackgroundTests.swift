import XCTest
import Darwin
@testable import EcoCoreKit

/// Bug 2: children forked by a demoted parent inherit its background state.
final class InheritedBackgroundTests: XCTestCase {
    private func controller(_ tree: ChildTree, tick: TimeInterval = 0.02) -> ModeController {
        ModeController(runtime: tree.runtime(), config: EcoConfig(), tickInterval: tick, strategy: TestSupport.strategy())
    }

    func testChildSeenByAScanIsRestoredWithItsParent() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let parentBaseline = try XCTUnwrap(EcoSys.priority(tree.pid))
        // A sibling forked before the demotion gives the child's own baseline.
        let sibling = try tree.spawnSleep()
        let childBaseline = try XCTUnwrap(EcoSys.priority(sibling))
        let threadBaseline = try XCTUnwrap(TestSupport.threadPriority(sibling))

        let engine = controller(tree)
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 2 })

        let child = try tree.spawnSleep()
        XCTAssertEqual(EcoSys.priority(child), 4, "the kernel lets the child inherit the background state")
        usleep(400_000) // several scans

        engine.setMode(.off)
        XCTAssertEqual(EcoSys.priority(tree.pid), parentBaseline)
        XCTAssertEqual(EcoSys.priority(child), childBaseline, "inherited background state must be undone")
        XCTAssertEqual(TestSupport.threadPriority(child), threadBaseline)
        XCTAssertTrue(engine.status.lastRestoreClean)
    }

    func testChildBornBetweenScansIsRestored() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let subshell = "(sleep 60; :) & echo $!"
        // Thread baselines per kind of child: for a niced process they differ between fork and exec.
        let execedBaseline = TestSupport.threadPriority(try tree.spawnSleep())
        let forkedBaseline = TestSupport.threadPriority(try tree.spawn(subshell))
        let parentBaseline = TestSupport.threadPriority(tree.pid)

        let engine = controller(tree, tick: 3600) // exactly one scan, before the fork
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount >= 3 })
        let execed = try tree.spawnSleep()
        // Subshell: fork without exec. `pti_priority` is stale (31) here although the thread runs at 4.
        let forked = try tree.spawn(subshell)
        XCTAssertTrue(TestSupport.waitUntil { TestSupport.threadPriority(forked) == 4 })
        XCTAssertEqual(EcoSys.priority(forked), 4)

        engine.setMode(.off)
        XCTAssertEqual(TestSupport.threadPriority(tree.pid), parentBaseline)
        XCTAssertEqual(TestSupport.threadPriority(execed), execedBaseline)
        XCTAssertEqual(TestSupport.threadPriority(forked), forkedBaseline)
        XCTAssertTrue(engine.status.lastRestoreClean)
    }

    func testAdoptedChildIsRestoredEvenAfterItsParentExits() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = EcoSys.priority(tree.pid)
        let engine = controller(tree)
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        let child = try tree.spawnSleep()
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 2 })
        tree.exitShell()
        XCTAssertTrue(TestSupport.waitUntil { ChildTree.info(child)?.pbi_ppid == 1 })
        engine.setMode(.off)
        XCTAssertEqual(EcoSys.priority(child), baseline)
    }

    /// `taskpolicy -b` sets the process's own background flag, which no other process can clear.
    func testSelfBackgroundedChildIsReportedAndRetriesStop() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let calls = Counter()
        var runtime = tree.runtime()
        runtime.setBackground = { calls.add(); return EcoSys.setBackground($0, background: $1) }
        let engine = ModeController(runtime: runtime, config: EcoConfig(), tickInterval: 0.02, strategy: TestSupport.strategy())
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        let child = try tree.spawn("/usr/sbin/taskpolicy -b /bin/sleep 60 & echo $!")
        XCTAssertTrue(TestSupport.waitUntil { ChildTree.name(child) == "sleep" })
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 2 })

        engine.setMode(.off)
        XCTAssertGreaterThan(EcoSys.priority(tree.pid) ?? 0, 4)
        usleep(1_600_000) // about 1 s of late sweeps, plus slack
        let settled = calls.value
        usleep(300_000)
        XCTAssertEqual(calls.value, settled, "retries must stop")
        XCTAssertEqual(EcoSys.priority(child), 4)
        XCTAssertFalse(engine.status.lastRestoreClean)
        XCTAssertEqual(engine.status.residualProcessCount, 1, "failure must not be reported as 0 residual")

        // Going through another mode must not launder it into "originally background".
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        engine.setMode(.off)
        XCTAssertEqual(engine.status.residualProcessCount, 1)

        // Once it exits, an active mode stops reporting it even though retries are exhausted.
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        usleep(600_000)
        XCTAssertEqual(engine.status.residualProcessCount, 1)
        kill(child, SIGKILL)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.residualProcessCount == 0 })
    }

    func testExhaustedResidualIsClearedInOffModeOnceTheProcessExits() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ecocore-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = ModeController(runtime: tree.runtime(recordURL: url), config: EcoConfig(), tickInterval: 0.02, strategy: TestSupport.strategy())
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        let child = try tree.spawn("/usr/sbin/taskpolicy -b /bin/sleep 60 & echo $!")
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 2 })
        engine.setMode(.off)
        usleep(1_600_000) // retries are exhausted
        XCTAssertEqual(engine.status.residualProcessCount, 1)
        XCTAssertEqual(Set(RestoreRecord.load(from: url).keys), [child])
        kill(child, SIGKILL)
        XCTAssertTrue(TestSupport.waitUntil(2.5) { engine.status.lastRestoreClean })
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// The parent's restore is lost (as during an exec) and has to be repeated: that must not make
    /// its older, natively background child look like ours.
    func testRepeatedParentRestoreDoesNotClaimNativeBackgroundChild() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = EcoSys.priority(tree.pid)
        let native = try tree.spawnSleep()
        XCTAssertTrue(EcoSys.setBackground(native, background: true))
        let clears = Counter(), reads = Counter()
        var runtime = tree.runtime()
        runtime.setBackground = { pid, background in
            if pid == tree.pid, !background {
                clears.add()
                if clears.value == 1 { return true } // lost
            }
            return EcoSys.setBackground(pid, background: background)
        }
        runtime.priority = { pid in
            if pid == tree.pid, clears.value == 1 {
                reads.add()
                if reads.value == 1 { return 31 } // the verification is fooled as well
            }
            return EcoSys.priority(pid)
        }
        let engine = ModeController(runtime: runtime, config: EcoConfig(), tickInterval: 0.02, strategy: TestSupport.strategy())
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        engine.setMode(.off)
        usleep(1_300_000)
        XCTAssertGreaterThan(clears.value, 1)
        XCTAssertEqual(EcoSys.priority(tree.pid), baseline)
        XCTAssertEqual(EcoSys.priority(native), 4, "it was in the background before EcoCore")
    }

    func testChildForkedWhileTheParentRestoreIsStillFailingIsRestored() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = EcoSys.priority(tree.pid)
        let released = Counter()
        var runtime = tree.runtime()
        runtime.setBackground = { pid, background in
            if pid == tree.pid, !background, released.value == 0 { return true } // no effect yet
            return EcoSys.setBackground(pid, background: background)
        }
        let engine = ModeController(runtime: runtime, config: EcoConfig(), tickInterval: 0.02, strategy: TestSupport.strategy())
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        engine.setMode(.off)
        XCTAssertEqual(engine.status.residualProcessCount, 1)
        let child = try tree.spawn("sleep 60 & echo $!")
        released.add()
        usleep(1_500_000)
        XCTAssertEqual(EcoSys.priority(tree.pid), baseline)
        XCTAssertEqual(EcoSys.priority(child), baseline)
        XCTAssertTrue(engine.status.lastRestoreClean)
    }

    func testNativeBackgroundChildStartedBeforeDemotionIsNotTouched() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let native = try tree.spawnSleep()
        XCTAssertTrue(EcoSys.setBackground(native, background: true)) // like `taskpolicy -b -p`
        let engine = controller(tree)
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        usleep(300_000)
        engine.setMode(.off)
        XCTAssertEqual(EcoSys.priority(native), 4, "it was in the background before EcoCore")
        XCTAssertTrue(engine.status.lastRestoreClean)
    }

    /// A new terminal tab is terminal → login (root) → shell: `login` is not in the scan and its
    /// priority is unreadable, yet the shell inherited our background state through it.
    func testInheritanceThroughAnInvisibleIntermediateIsRestored() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = EcoSys.priority(tree.pid)
        let hidden = HiddenPid()
        var runtime = tree.runtime()
        runtime.scan = { tree.scan().filter { $0.pid != hidden.pid } }
        runtime.priority = { $0 == hidden.pid ? nil : EcoSys.priority($0) }
        let engine = ModeController(runtime: runtime, config: EcoConfig(), tickInterval: 0.02, strategy: TestSupport.strategy(scanInterval: 0.6))
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
        hidden.pid = try tree.spawn("(sleep 60; :) & echo $!")
        var shell: pid_t?
        XCTAssertTrue(TestSupport.waitUntil {
            shell = tree.scan().first { $0.ppid == hidden.pid }?.pid
            return shell != nil
        })
        let child = try XCTUnwrap(shell)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 2 })
        engine.setMode(.off)
        XCTAssertEqual(EcoSys.priority(child), baseline)
    }

    func testOriginOfOtherUsersProcessesIsReadable() {
        XCTAssertEqual(EcoSys.parent(1), 0)
        XCTAssertNotNil(EcoSys.startTime(1))
        XCTAssertEqual(EcoSys.parent(getpid()), getppid())
        XCTAssertNil(EcoSys.startTime(-1))
        XCTAssertNil(EcoSys.startTime(0))
    }

    /// Attribution must follow the inheritance chain, not mere ancestry.
    func testAttributionStopsAtAncestorsThatDidNotInheritFromUs() {
        final class World: @unchecked Sendable {
            let lock = NSLock()
            var entries: [ProcessEntry] = []
            var priority: [pid_t: Int32] = [:]
            var cleared: Set<pid_t> = []
            func with<T>(_ body: (World) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
        }
        func entry(_ pid: pid_t, _ ppid: pid_t, protected: Bool = false) -> ProcessEntry {
            ProcessEntry(pid: pid, ppid: ppid, uid: getuid(), path: "/x/\(pid)", name: "p", bundlePath: nil,
                         bundleIdentifier: nil, displayName: "p", isSystemPath: protected, isProtected: protected)
        }
        let future = UInt64(Date().timeIntervalSince1970 * 1_000_000) + 60_000_000
        let start: [pid_t: UInt64] = [10: 1, 11: 2, 12: 3, 13: 4,
                                      20: future, 21: future, 22: future, 23: future, 24: future, 25: future]
        let world = World()
        // 10 normal; 11 native background, 12 protected normal, 13 protected native background: all children of 10.
        world.entries = [entry(10, 1), entry(11, 10), entry(12, 10, protected: true), entry(13, 10, protected: true)]
        world.priority = [10: 31, 11: 4, 12: 31, 13: 4]
        let runtime = EngineRuntime(
            scan: { world.with { $0.entries } }, makeGroups: { _ in [] }, frontmost: { nil }, audioActive: { false },
            setBackground: { pid, background in
                world.with { w in
                    if !background { w.cleared.insert(pid) }
                    w.priority[pid] = background ? 4 : 31
                    return true
                }
            },
            signal: { _, _ in }, alive: { pid in world.with { $0.priority[pid] != nil } },
            cpuTimeNs: { _ in nil }, monotonicMs: { 0 },
            priority: { pid in world.with { $0.priority[pid] } }, startTime: { start[$0] }
        )
        let engine = ModeController(runtime: runtime, config: EcoConfig(), tickInterval: 0.02, strategy: TestSupport.strategy())
        defer { engine.shutdown() }
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })

        world.with { w in
            // Listed child-first: 21 (protected) is a child of 10, and 20 a child of 21 → both ours.
            w.entries = [entry(20, 21), entry(21, 10, protected: true), entry(22, 11), entry(23, 12), entry(24, 13), entry(25, 1)] + w.entries
            for pid: pid_t in 20...25 { w.priority[pid] = 4 }
        }
        XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 3 })
        engine.setMode(.off)
        XCTAssertEqual(world.with { $0.cleared }, [10, 20, 21])
        XCTAssertTrue(engine.status.lastRestoreClean)
    }

    /// A priority change that hits a process in the middle of an exec can get lost.
    func testOffDuringExecStormLeavesNothingBehind() throws {
        for round in 0..<4 {
            let tree = try ChildTree()
            defer { tree.killAll() }
            let engine = controller(tree)
            defer { engine.shutdown() }
            let loop = "i=$0; [ $i -gt 0 ] && exec /bin/bash -c \"$1\" $((i-1)) \"$1\"; exec /bin/sleep 20"
            for _ in 0..<12 {
                _ = try tree.spawn("L='\(loop)'; /bin/bash -c \"$L\" 150 \"$L\" & echo $!")
            }
            engine.setMode(.efficiency)
            XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount >= 12 })
            usleep(useconds_t(20_000 + round * 15_000))
            // Off, quit, and a direct switch to another mode all restore.
            switch round % 3 {
            case 0: engine.setMode(.off)
            case 1: engine.shutdown()
            default:
                engine.setMode(.extreme)
                XCTAssertTrue(TestSupport.waitUntil { engine.status.mode == .extreme })
                usleep(300_000)
                engine.setMode(.off)
            }
            usleep(1_300_000)
            let left = tree.scan().map(\.pid).filter { (EcoSys.priority($0) ?? 31) <= 4 }
            XCTAssertEqual(left, [], "round \(round), residual=\(engine.status.residualProcessCount)")
        }
    }

    /// Switching off while the parent forks as fast as it can.
    func testOffDuringForkStormLeavesNothingBehind() throws {
        for round in 0..<5 {
            let tree = try ChildTree()
            defer { tree.killAll() }
            let baseline = try XCTUnwrap(EcoSys.priority(tree.pid))
            let engine = controller(tree)
            defer { engine.shutdown() }
            engine.setMode(.efficiency)
            XCTAssertTrue(TestSupport.waitUntil { engine.status.managedProcessCount == 1 })
            _ = try tree.spawn("(i=0; while [ $i -lt 150 ]; do /bin/sleep 20 & i=$((i+1)); done; wait) & echo $!")
            usleep(useconds_t(20_000 + round * 25_000))
            // Quitting has no timer to fall back on, so cover both ways out.
            if round % 2 == 0 { engine.setMode(.off) } else { engine.shutdown() }
            let clean = engine.status.lastRestoreClean
            usleep(1_200_000)
            let left = tree.scan().map(\.pid).filter { (EcoSys.priority($0) ?? baseline) <= 4 }
            XCTAssertEqual(left, [], "round \(round), clean=\(clean), of \(tree.scan().count)")
        }
    }
}

private final class HiddenPid: @unchecked Sendable {
    private let lock = NSLock()
    private var value: pid_t = -1
    var pid: pid_t {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
