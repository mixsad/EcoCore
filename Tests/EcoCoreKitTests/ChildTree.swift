import Foundation
import XCTest
import Darwin
@testable import EcoCoreKit

/// A real shell child that forks further children on command. Everything runs in the shell's own
/// process group, and `scan()` only ever reports that group, so an engine driven by it can never
/// see (or touch) any other process on the machine.
final class ChildTree {
    let pid: pid_t
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init() throws {
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while read -r line; do eval \"$line\"; done"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        pid = process.processIdentifier
        guard getpgid(pid) == pid else {
            process.terminate()
            throw XCTSkip("child shell did not get its own process group")
        }
        // /bin/sh re-execs itself, and a priority change racing with an exec can get lost.
        XCTAssertEqual(try spawn("echo $$"), pid)
    }

    /// Runs a command in the shell and returns the pid it prints.
    func spawn(_ command: String) throws -> pid_t {
        input.fileHandleForWriting.write(Data((command + "\n").utf8))
        var line = Data()
        while let byte = try output.fileHandleForReading.read(upToCount: 1), byte != Data([10]) {
            if byte.isEmpty { break }
            line.append(byte)
        }
        let child = try XCTUnwrap(pid_t(String(decoding: line, as: UTF8.self)))
        XCTAssertEqual(getpgid(child), pid)
        return child
    }

    /// fork + exec.
    func spawnSleep() throws -> pid_t {
        let child = try spawn("sleep 60 & echo $!")
        // Wait for the exec so the priority reading is settled.
        for _ in 0..<200 where Self.name(child) != "sleep" { usleep(5_000) }
        XCTAssertEqual(Self.name(child), "sleep")
        return child
    }

    func exitShell() {
        input.fileHandleForWriting.write(Data("exit\n".utf8))
        process.waitUntilExit()
    }

    func killAll() {
        // Repeat: a fork racing with the first SIGKILL would otherwise leave an orphan behind.
        for _ in 0..<200 where kill(-pid, SIGKILL) == 0 { usleep(5_000) }
        if process.isRunning { process.waitUntilExit() }
    }

    static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func name(_ pid: pid_t) -> String? {
        guard var info = info(pid) else { return nil }
        return withUnsafeBytes(of: &info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    func scan() -> [ProcessEntry] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listpgrppids(pid, &pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(0, count)).compactMap { child in
            guard child > 1, getpgid(child) == pid, let info = Self.info(child) else { return nil }
            return ProcessEntry(
                pid: child, ppid: pid_t(info.pbi_ppid), uid: getuid(),
                path: "/Applications/EcoTree.app/Contents/MacOS/tree", name: "tree",
                bundlePath: "/Applications/EcoTree.app", bundleIdentifier: "app.ecocore.test.tree",
                displayName: "Tree", isSystemPath: false, isProtected: false
            )
        }
    }

    /// Real syscalls, restricted to this tree.
    func runtime(recordURL: URL? = nil) -> EngineRuntime {
        let scanner = ProcessScanner()
        return EngineRuntime(
            scan: { [self] in scan() },
            makeGroups: { scanner.groups(from: $0) },
            frontmost: { nil },
            audioActive: { false },
            setBackground: { EcoSys.setBackground($0, background: $1) },
            signal: { _ = kill($0, $1) },
            alive: { kill($0, 0) == 0 },
            cpuTimeNs: { EcoSys.cpuTimeNs($0) },
            monotonicMs: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 },
            priority: { EcoSys.priority($0) },
            startTime: { EcoSys.startTime($0) },
            parent: { EcoSys.parent($0) },
            recordURL: recordURL
        )
    }
}

enum TestSupport {
    static func strategy(scanInterval: TimeInterval = 0.1) -> StrategyProfile {
        StrategyProfile(
            name: "test", performanceCores: 8, efficiencyCores: 2, supportsEfficiencyCluster: true,
            foregroundBudgetCores: 1.0, maxDebtMs: 800, scanInterval: scanInterval,
            heartbeatPeriod: 0.6, heartbeatPulse: 0.1,
            efficiencyNote: "", extremeNote: "", recommendation: ""
        )
    }

    static func waitUntil(_ timeout: TimeInterval = 3.0, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(5_000)
        }
        return condition()
    }

    /// The scheduling priority the kernel really applies to the process's first thread.
    static func threadPriority(_ pid: pid_t) -> Int32? {
        var thread: UInt64 = 0
        guard proc_pidinfo(pid, PROC_PIDLISTTHREADS, 0, &thread, 8) == 8 else { return nil }
        var info = proc_threadinfo()
        let size = Int32(MemoryLayout<proc_threadinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTHREADINFO, thread, &info, size) == size else { return nil }
        return info.pth_priority
    }

    static func isStopped(_ pid: pid_t) -> Bool {
        ChildTree.info(pid)?.pbi_status == UInt32(SSTOP)
    }

    /// Simulates SIGKILL: the controller is leaked, so neither `deinit` nor `shutdown` ever runs.
    /// Use together with a huge `tickInterval` so its timer never fires again either.
    static func abandon(_ controller: ModeController) {
        _ = Unmanaged.passRetained(controller)
    }
}
