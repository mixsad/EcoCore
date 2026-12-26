import XCTest
import Darwin
import CProc

final class CProcTests: XCTestCase {
    /// Regression: `ec_list_pids` used to divide `proc_listallpids`'s PID count by
    /// `sizeof(pid_t)`, so `ProcessScanner` only saw about a quarter of all processes.
    func testListPidsReturnsPidCountNotByteLength() {
        var small = [pid_t](repeating: 0, count: 2)
        let smallCount = small.withUnsafeMutableBufferPointer { buffer in
            ec_list_pids(buffer.baseAddress, Int32(buffer.count))
        }
        XCTAssertEqual(smallCount, 2, "a 2-slot buffer must fill with 2 pids, not 2 / 4")

        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(pids.withUnsafeMutableBufferPointer { buffer in
            ec_list_pids(buffer.baseAddress, Int32(buffer.count))
        })
        XCTAssertGreaterThan(count, 20)
        XCTAssertLessThanOrEqual(count, pids.count)
        XCTAssertTrue(pids.prefix(count).contains(getpid()), "the scan must include every live pid it returned")
        // proc_listallpids can leave the kernel_task slot (pid 0) in the buffer.
        XCTAssertGreaterThan(pids.prefix(count).filter { $0 > 0 }.count, count - 5)
    }
}