import XCTest
import Darwin
@testable import EcoCoreKit

/// End-to-end integration tests against real child processes and real `setpriority` / signals.
/// They verify that switching off (or quitting) leaves zero background-priority or stopped
/// processes behind.
final class LiveRestoreTests: XCTestCase {
    private struct Worker {
        let process: Process
        let pid: pid_t
    }

    private final class SignalLog: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [(pid: pid_t, sig: Int32)] = []
        func record(_ pid: pid_t, _ sig: Int32) {
            lock.lock(); log.append((pid, sig)); lock.unlock()
        }
        func signals(for pid: pid_t) -> [Int32] {
            lock.lock(); defer { lock.unlock() }
            return log.filter { $0.pid == pid }.map(\.sig)
        }
    }

    /// Wraps real task CPU time with a deterministic, cumulative boost so the throttle decision
    /// does not depend on how much CPU the scheduler hands to a background-priority test process
    /// on a busy machine. System calls (SIGSTOP/SIGCONT/setpriority) are all real.
    private final class SyntheticCPU: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: [pid_t: Int] = [:]
        private var offsetNs: [pid_t: UInt64] = [:]
        private let boostPerReadNs: UInt64 = 50_000_000

        func arm(_ pids: [pid_t], reads: Int) {
            lock.lock()
            for pid in pids {
                remaining[pid] = reads
                offsetNs[pid] = 0
            }
            lock.unlock()
        }

        func read(_ pid: pid_t) -> UInt64? {
            let real = EcoSys.cpuTimeNs(pid) ?? 0
            lock.lock(); defer { lock.unlock() }
            if let left = remaining[pid], left > 0 {
                remaining[pid] = left - 1
                offsetNs[pid, default: 0] += boostPerReadNs
            }
            return real + offsetNs[pid, default: 0]
        }
    }

    private func spawnYes() throws -> Worker {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return Worker(process: process, pid: process.processIdentifier)
    }

    private func entry(pid: pid_t, bundlePath: String, name: String) -> ProcessEntry {
        ProcessEntry(
            pid: pid,
            ppid: getppid(),
            uid: getuid(),
            path: "\(bundlePath)/Contents/MacOS/\(name)",
            name: name,
            bundlePath: bundlePath,
            bundleIdentifier: "app.ecocore.test.\(name.lowercased())",
            displayName: name,
            isSystemPath: false,
            isProtected: false
        )
    }

    private func stat(of pid: pid_t) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-o", "stat=", "-p", "\(pid)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try? process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isStopped(_ pid: pid_t) -> Bool {
        stat(of: pid).hasPrefix("T")
    }

    private func priority(_ pid: pid_t) -> Int32? {
        EcoSys.priority(pid)
    }

    private func waitUntil(_ timeout: TimeInterval = 3.0, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(5_000)
        }
        return condition()
    }

    private func strategy() -> StrategyProfile {
        StrategyProfile(
            name: "集成测试策略",
            performanceCores: 8,
            efficiencyCores: 2,
            supportsEfficiencyCluster: true,
            foregroundBudgetCores: 1.0,
            maxDebtMs: 250,
            scanInterval: 0.3,
            heartbeatPeriod: 0.4,
            heartbeatPulse: 0.1,
            efficiencyNote: "",
            extremeNote: "",
            recommendation: ""
        )
    }

    func testLiveEfficiencyExtremeAndSynchronousOffRestore() throws {
        let frontPath = "/Applications/EcoLiveFront.app"
        let backPath = "/Applications/EcoLiveBack.app"

        let frontWorkers = try (0..<2).map { _ in try spawnYes() }
        let back = try spawnYes()
        let workers = frontWorkers + [back]
        defer {
            for worker in workers where worker.process.isRunning {
                kill(worker.pid, SIGKILL)
            }
        }

        let frontPids = frontWorkers.map(\.pid)
        let allPids = frontPids + [back.pid]
        let front = frontWorkers[0]
        var entries = frontWorkers.map { entry(pid: $0.pid, bundlePath: frontPath, name: "Front") }
        entries.append(entry(pid: back.pid, bundlePath: backPath, name: "Back"))
        let groups = [
            AppGroup(id: frontPath, bundlePath: frontPath, bundleIdentifier: "app.ecocore.test.front", displayName: "Front", pids: frontPids),
            AppGroup(id: backPath, bundlePath: backPath, bundleIdentifier: "app.ecocore.test.back", displayName: "Back", pids: [back.pid])
        ]

        let signals = SignalLog()
        let cpu = SyntheticCPU()
        let runtime = EngineRuntime(
            scan: { entries },
            makeGroups: { _ in groups },
            frontmost: { FrontmostApp(bundlePath: frontPath, pid: front.pid, name: "Front") },
            audioActive: { false },
            setBackground: { pid, background in EcoSys.setBackground(pid, background: background) },
            signal: { pid, sig in
                signals.record(pid, sig)
                _ = kill(pid, sig)
            },
            alive: { pid in kill(pid, 0) == 0 },
            cpuTimeNs: { pid in cpu.read(pid) },
            monotonicMs: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 },
            priority: { pid in EcoSys.priority(pid) },
            audioActivePids: { [] }
        )

        let controller = ModeController(runtime: runtime, config: EcoConfig(), tickInterval: 0.04, strategy: strategy())
        defer {
            controller.shutdown()
            for worker in workers where worker.process.isRunning {
                kill(worker.pid, SIGKILL)
            }
        }

        // Sanity: everything starts at a normal (non-background) priority and running.
        // The exact baseline value depends on the caller's QoS (31 in a local terminal,
        // 20 under a plain CI runner), so record it per pid and assert restore to it.
        let baseline = Dictionary(uniqueKeysWithValues: allPids.map { ($0, priority($0)) })
        for pid in allPids {
            let start = baseline[pid] ?? nil
            XCTAssertNotNil(start, "pid \(pid) should report a priority")
            if let start {
                XCTAssertGreaterThan(start, EcoSys.backgroundPriorityCeiling, "pid \(pid) should start above background priority")
            }
            XCTAssertFalse(isStopped(pid))
        }

        // 1. Efficiency mode: all three workers drop to background priority, none is stopped.
        controller.setMode(.efficiency)
        XCTAssertTrue(waitUntil { controller.status.mode == .efficiency && controller.status.managedProcessCount == 3 })
        XCTAssertTrue(waitUntil(2.0) { allPids.allSatisfy { priority($0) == 4 } })
        for pid in allPids {
            XCTAssertFalse(isStopped(pid), "efficiency mode must never stop pid \(pid)")
        }

        // 2. Extreme: back app gets frozen, front group gets throttled to one core's CPU time.
        cpu.arm(frontPids, reads: 4)
        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { controller.status.mode == .extreme && controller.status.frozenGroupCount == 1 })
        XCTAssertTrue(waitUntil(2.5) { isStopped(back.pid) }, "background app should be SIGSTOPped in extreme mode")
        XCTAssertTrue(
            waitUntil(2.5) { frontPids.allSatisfy { signals.signals(for: $0).contains(SIGSTOP) } },
            "frontmost group consuming more than the foreground budget should be SIGSTOPped"
        )

        // 3. Switching off must restore everything before returning.
        controller.setMode(.off)
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        XCTAssertEqual(controller.status.residualProcessCount, 0)
        for pid in allPids {
            XCTAssertEqual(priority(pid), baseline[pid] ?? nil, "pid \(pid) must be back at its normal priority right after off")
        }
        XCTAssertTrue(waitUntil(0.5) { allPids.allSatisfy { !isStopped($0) } }, "no worker may stay SIGSTOPped after off")
        for pid in frontPids where signals.signals(for: pid).contains(SIGSTOP) {
            XCTAssertEqual(signals.signals(for: pid).last, SIGCONT, "throttle stop on pid \(pid) must be released with SIGCONT on off")
        }

        // 4. Enter extreme again and shut the engine down (as on quit): still fully restored.
        cpu.arm(frontPids, reads: 4)
        controller.setMode(.extreme)
        XCTAssertTrue(waitUntil { controller.status.mode == .extreme && controller.status.managedProcessCount == 3 })
        XCTAssertTrue(waitUntil(2.5) { isStopped(back.pid) })
        XCTAssertTrue(waitUntil(2.5) { frontPids.allSatisfy { signals.signals(for: $0).filter { $0 == SIGSTOP }.count >= 2 } })
        controller.shutdown()
        XCTAssertEqual(controller.status.mode, .off)
        XCTAssertTrue(controller.status.lastRestoreClean)
        for pid in allPids {
            XCTAssertEqual(priority(pid), baseline[pid] ?? nil, "shutdown must restore pid \(pid)")
        }
        XCTAssertTrue(waitUntil(0.5) { allPids.allSatisfy { !isStopped($0) } }, "shutdown must resume every stopped worker")
        for pid in frontPids {
            XCTAssertEqual(signals.signals(for: pid).last, SIGCONT, "shutdown must release throttle stop on pid \(pid)")
        }
        XCTAssertEqual(signals.signals(for: back.pid).last, SIGCONT, "shutdown must release frozen background pid")

        // Workers must still be alive and runnable — we restored, not killed.
        for pid in allPids {
            XCTAssertEqual(kill(pid, 0), 0, "pid \(pid) should still be alive")
        }
    }
}