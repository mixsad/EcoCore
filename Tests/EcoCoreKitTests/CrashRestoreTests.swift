import XCTest
import Darwin
@testable import EcoCoreKit

/// Bug 1: a SIGKILLed EcoCore must not leave processes demoted or stopped forever.
final class CrashRestoreTests: XCTestCase {
    private var directory: URL!
    private var recordURL: URL { directory.appendingPathComponent("nested/restore-record.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ecocore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func controller(_ runtime: EngineRuntime, tick: TimeInterval = 0.02) -> ModeController {
        ModeController(runtime: runtime, config: EcoConfig(), tickInterval: tick, strategy: TestSupport.strategy())
    }

    /// Runs one tick of `mode` and then "SIGKILLs" the engine.
    private func crash(_ tree: ChildTree, in mode: EcoMode) {
        let first = controller(tree.runtime(recordURL: recordURL), tick: 3600)
        first.setMode(mode)
        XCTAssertTrue(TestSupport.waitUntil { first.status.managedProcessCount > 0 })
        TestSupport.abandon(first)
    }

    func testReopenAfterKillThenOffRestoresPriority() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = try XCTUnwrap(EcoSys.priority(tree.pid))
        XCTAssertGreaterThan(baseline, 4)

        crash(tree, in: .efficiency)
        XCTAssertEqual(EcoSys.priority(tree.pid), 4)

        let second = controller(tree.runtime(recordURL: recordURL))
        defer { second.shutdown() }
        second.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { second.status.mode == .efficiency })
        XCTAssertEqual(second.status.managedProcessCount, 1, "the survivor must be managed again, not mistaken for native background")
        second.setMode(.off)
        XCTAssertEqual(EcoSys.priority(tree.pid), baseline, "reopen + off must restore the survivor")
        XCTAssertTrue(second.status.lastRestoreClean)
    }

    func testReopenAfterKillInExtremeModeResumesStoppedProcess() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = try XCTUnwrap(EcoSys.priority(tree.pid))

        crash(tree, in: .extreme)
        XCTAssertTrue(TestSupport.waitUntil { TestSupport.isStopped(tree.pid) })

        let second = controller(tree.runtime(recordURL: recordURL))
        defer { second.shutdown() }
        XCTAssertTrue(TestSupport.waitUntil(1) { !TestSupport.isStopped(tree.pid) }, "launch must SIGCONT recorded processes")
        XCTAssertEqual(EcoSys.priority(tree.pid), baseline)
    }

    private func recordedPids() -> Set<pid_t> {
        Set(RestoreRecord.load(from: recordURL).keys)
    }

    func testRecordIsOnDiskBeforeAnyProcessIsTouchedAndClearedAfterCleanOff() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        var runtime = tree.runtime(recordURL: recordURL)
        let url = recordURL
        let violations = Counter()
        let stops = Counter()
        runtime.setBackground = { pid, background in
            if background, RestoreRecord.load(from: url)[pid]?.demotedAt == nil { violations.add() }
            return EcoSys.setBackground(pid, background: background)
        }
        runtime.signal = { pid, sig in
            if sig == SIGSTOP {
                stops.add()
                if RestoreRecord.load(from: url)[pid] == nil { violations.add() }
            }
            _ = kill(pid, sig)
        }
        let engine = controller(runtime)
        defer { engine.shutdown() }
        engine.setMode(.extreme)
        XCTAssertTrue(TestSupport.waitUntil { stops.value > 0 })
        XCTAssertEqual(violations.value, 0)
        engine.setMode(.off)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "clean off must clear the record")
    }

    func testRecordIsOnlyRewrittenWhenTheSetChanges() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let ticks = Counter()
        var runtime = tree.runtime(recordURL: recordURL)
        runtime.scan = { ticks.add(); return tree.scan() }
        let engine = controller(runtime)
        defer { engine.shutdown() }
        engine.setMode(.extreme)
        XCTAssertTrue(TestSupport.waitUntil { self.recordedPids() == [tree.pid] })
        // An atomic write always produces a new inode.
        func inode() throws -> Int {
            try XCTUnwrap(FileManager.default.attributesOfItem(atPath: recordURL.path)[.systemFileNumber] as? Int)
        }
        let before = try inode()
        let scans = ticks.value
        XCTAssertTrue(TestSupport.waitUntil { ticks.value >= scans + 8 }) // several freeze/pulse cycles
        XCTAssertEqual(try inode(), before)

        let child = try tree.spawnSleep()
        XCTAssertTrue(TestSupport.waitUntil { self.recordedPids() == [tree.pid, child] })
        XCTAssertNotEqual(try inode(), before)
    }

    func testReusedPidAndStopOnlyRecordsNeverChangePriority() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let other = try tree.spawnSleep()
        for pid in [tree.pid, other] { XCTAssertTrue(EcoSys.setBackground(pid, background: true)) }
        let start = try XCTUnwrap(EcoSys.startTime(tree.pid))
        let otherStart = try XCTUnwrap(EcoSys.startTime(other))
        try RestoreRecord.save([
            tree.pid: RestoreRecord(pid: tree.pid, startTime: start - 1, demotedAt: start), // another process
            other: RestoreRecord(pid: other, startTime: otherStart, demotedAt: nil) // only ever stopped
        ], to: recordURL)

        let engine = controller(tree.runtime(recordURL: recordURL))
        defer { engine.shutdown() }
        XCTAssertEqual(EcoSys.priority(tree.pid), 4)
        XCTAssertEqual(EcoSys.priority(other), 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordURL.path))
    }

    func testDamagedRecordsAreIgnored() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        try FileManager.default.createDirectory(at: recordURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let hostile = #"[{"pid":-1,"startTime":0,"demotedAt":1},{"pid":0,"startTime":0,"demotedAt":1},{"pid":1,"startTime":0},{"pid":1,"startTime":0}]"#
        for content in ["", "{", "[1,2]", #"{"pid":5}"#, hostile] {
            try Data(content.utf8).write(to: recordURL)
            var runtime = tree.runtime(recordURL: recordURL)
            let touched = Counter()
            runtime.signal = { _, _ in touched.add() }
            runtime.setBackground = { _, _ in touched.add(); return true }
            let engine = controller(runtime)
            XCTAssertEqual(touched.value, 0, content)
            engine.shutdown()
        }
        // A damaged file does not get in the way of normal use either.
        try Data("garbage".utf8).write(to: recordURL)
        let engine = controller(tree.runtime(recordURL: recordURL))
        engine.setMode(.efficiency)
        XCTAssertTrue(TestSupport.waitUntil { self.recordedPids() == [tree.pid] })
        engine.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordURL.path))
    }

    func testNothingIsTouchedWhenTheRecordCannotBeWritten() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = EcoSys.priority(tree.pid)
        // The parent "directory" is a file.
        try Data().write(to: directory.appendingPathComponent("nested"))
        let engine = controller(tree.runtime(recordURL: recordURL))
        defer { engine.shutdown() }
        engine.setMode(.extreme)
        XCTAssertTrue(TestSupport.waitUntil { engine.status.lastError != nil })
        usleep(200_000)
        XCTAssertEqual(EcoSys.priority(tree.pid), baseline)
        XCTAssertFalse(TestSupport.isStopped(tree.pid))
        XCTAssertEqual(engine.status.managedProcessCount, 0)
        engine.setMode(.off)
        XCTAssertNil(engine.status.lastError)
    }

    func testChildBornWhileEcoCoreWasDeadIsRecovered() throws {
        let tree = try ChildTree()
        defer { tree.killAll() }
        let baseline = EcoSys.priority(tree.pid)
        crash(tree, in: .efficiency)
        let child = try tree.spawnSleep()
        XCTAssertEqual(EcoSys.priority(child), 4)

        let second = controller(tree.runtime(recordURL: recordURL))
        defer { second.shutdown() }
        XCTAssertEqual(EcoSys.priority(tree.pid), baseline)
        XCTAssertEqual(EcoSys.priority(child), baseline)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
