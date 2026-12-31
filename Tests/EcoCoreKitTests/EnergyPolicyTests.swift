import XCTest
import Darwin
@testable import EcoCoreKit

final class EnergyPolicyTests: XCTestCase {
    /// Exercise actual stop/resume on our own worker, even on hosts denying setpriority.
    /// The two intervals use the same process, not a synthetic CPU counter.
    func testIsolatedWorkerConsumesLessCPUAndResumes() throws {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
        worker.standardOutput = FileHandle.nullDevice
        try worker.run()
        let pid = worker.processIdentifier
        defer {
            if worker.isRunning {
                kill(pid, SIGCONT)
                kill(pid, SIGKILL)
                worker.waitUntilExit()
            }
        }
        let app = "/Applications/EcoTestWorker.app"
        let entry = ProcessEntry(pid: pid, ppid: getpid(), uid: getuid(), path: "/usr/bin/yes",
                                 name: "Worker", bundlePath: app, bundleIdentifier: "test.worker",
                                 displayName: "Worker", isSystemPath: false, isProtected: false)
        let scanner = ProcessScanner()
        let runtime = EngineRuntime(
            scan: { [entry] }, makeGroups: { scanner.groups(from: $0) },
            frontmost: { FrontmostApp(bundlePath: nil, pid: 1, name: "Other") },
            audioActive: { false }, setBackground: { _, _ in false },
            signal: { target, sig in if target == pid { _ = kill(target, sig) } },
            alive: { $0 == pid && kill(pid, 0) == 0 }, cpuTimeNs: EcoSys.cpuTimeNs,
            monotonicMs: { ProcessInfo.processInfo.systemUptime * 1000 },
            priority: EcoSys.priority, startTime: EcoSys.startTime
        )
        let engine = ModeController(runtime: runtime, config: EcoConfig(), strategy: TestSupport.strategy())
        defer { engine.shutdown() }

        func cpuRate() throws -> Double {
            let before = try XCTUnwrap(EcoSys.cpuTimeNs(pid))
            let start = ProcessInfo.processInfo.systemUptime
            Thread.sleep(forTimeInterval: 1.8)
            let after = try XCTUnwrap(EcoSys.cpuTimeNs(pid))
            return Double(after - before) / 1e9 / (ProcessInfo.processInfo.systemUptime - start)
        }
        let normal = try cpuRate()
        engine.setMode(.extreme)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.mode == .extreme && TestSupport.isStopped(pid) })
        XCTAssertEqual(engine.status.failedDemotionCount, 1)
        XCTAssertEqual(engine.status.managedProcessCount, 0)
        let limited = try cpuRate()
        engine.setMode(.off)
        XCTAssertTrue(TestSupport.waitUntil { !TestSupport.isStopped(pid) })
        let recovered = try cpuRate()
        print("Isolated worker CPU seconds per second, off / extreme / off", normal, limited, recovered)
        XCTAssertGreaterThan(normal, 0)
        XCTAssertGreaterThan(recovered, 0)
        XCTAssertLessThan(limited, 0.6 * (normal + recovered) / 2)
        XCTAssertTrue(engine.status.lastRestoreClean)
    }
}
