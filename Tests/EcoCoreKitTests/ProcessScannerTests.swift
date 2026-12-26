import XCTest
import Darwin
@testable import EcoCoreKit

final class ProcessScannerTests: XCTestCase {
    func testAppBundlePathExtractsOutermostBundle() {
        let nested = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/120/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        XCTAssertEqual(ProcessScanner.appBundlePath(in: nested), "/Applications/Google Chrome.app")

        XCTAssertEqual(
            ProcessScanner.appBundlePath(in: "/System/Applications/Calculator.app/Contents/MacOS/Calculator"),
            "/System/Applications/Calculator.app"
        )
        XCTAssertEqual(
            ProcessScanner.appBundlePath(in: "/Applications/Safari.app/"),
            "/Applications/Safari.app"
        )
    }

    func testAppBundlePathRejectsNonBundlePaths() {
        XCTAssertNil(ProcessScanner.appBundlePath(in: "/bin/ls"))
        XCTAssertNil(ProcessScanner.appBundlePath(in: "/usr/local/bin/python3"))
        XCTAssertNil(ProcessScanner.appBundlePath(in: "Applications/Foo.app/Contents/MacOS/Foo"))
        XCTAssertNil(ProcessScanner.appBundlePath(in: ""))
    }

    private func entry(
        pid: pid_t,
        name: String,
        bundlePath: String? = nil,
        bundleID: String? = nil,
        displayName: String? = nil,
        protected: Bool = false
    ) -> ProcessEntry {
        ProcessEntry(
            pid: pid,
            ppid: 1,
            uid: getuid(),
            path: bundlePath.map { "\($0)/Contents/MacOS/\(name)" } ?? "/usr/local/bin/\(name)",
            name: name,
            bundlePath: bundlePath,
            bundleIdentifier: bundleID,
            displayName: displayName ?? name,
            isSystemPath: false,
            isProtected: protected
        )
    }

    func testGroupsBundleHelpersTogetherAndSkipProtected() {
        let scanner = ProcessScanner()
        let entries = [
            entry(pid: 101, name: "Google Chrome", bundlePath: "/Applications/Google Chrome.app", bundleID: "com.google.Chrome", displayName: "Google Chrome"),
            entry(pid: 102, name: "Google Chrome Helper", bundlePath: "/Applications/Google Chrome.app", bundleID: "com.google.Chrome.helper", displayName: "Google Chrome"),
            entry(pid: 202, name: "python3"),
            entry(pid: 50, name: "Finder", bundlePath: "/System/Library/CoreServices/Finder.app", bundleID: "com.apple.finder", protected: true)
        ]
        let groups = scanner.groups(from: entries)
        XCTAssertEqual(groups.count, 2)

        let chrome = groups.first { $0.bundlePath == "/Applications/Google Chrome.app" }
        XCTAssertEqual(chrome?.pids, [101, 102])
        XCTAssertEqual(chrome?.isApplication, true)
        XCTAssertEqual(chrome?.bundleIdentifier, "com.google.Chrome")

        let cli = groups.first { $0.id == "cli:202" }
        XCTAssertEqual(cli?.pids, [202])
        XCTAssertEqual(cli?.isApplication, false)
        XCTAssertFalse(groups.contains { $0.pids.contains(50) })
    }

    func testProtectedClassificationCoversSystemHelpersAndCryptexApps() {
        // A system XPC helper attributed to a third-party app via the responsibility API.
        XCTAssertTrue(ProcessScanner.isProtectedEntry(
            execPath: "/System/Library/PrivateFrameworks/SafariPlatformSupport.framework/Versions/A/XPCServices/com.apple.SafariPlatformSupport.Helper.xpc/Contents/MacOS/com.apple.SafariPlatformSupport.Helper",
            bundlePath: "/Applications/WeChat.app",
            ownApp: false
        ))
        // A user app whose executable lives in its own bundle stays manageable.
        XCTAssertFalse(ProcessScanner.isProtectedEntry(
            execPath: "/Applications/WeChat.app/Contents/MacOS/WeChat",
            bundlePath: "/Applications/WeChat.app",
            ownApp: false
        ))
        // Cryptexed Safari lives under /System but inside its own .app bundle.
        XCTAssertFalse(ProcessScanner.isProtectedEntry(
            execPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari",
            bundlePath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app",
            ownApp: false
        ))
        // CoreServices apps and bare system binaries stay protected.
        XCTAssertTrue(ProcessScanner.isProtectedEntry(
            execPath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
            bundlePath: "/System/Library/CoreServices/Finder.app",
            ownApp: false
        ))
        XCTAssertTrue(ProcessScanner.isProtectedEntry(
            execPath: "/bin/zsh",
            bundlePath: nil,
            ownApp: false
        ))
        XCTAssertTrue(ProcessScanner.isProtectedEntry(
            execPath: "/Applications/WeChat.app/Contents/MacOS/WeChat",
            bundlePath: "/Applications/WeChat.app",
            ownApp: true
        ))
    }

    func testLiveScanIncludesSelfAsProtected() throws {
        let scanner = ProcessScanner()
        let entries = scanner.scan()
        XCTAssertFalse(entries.isEmpty)

        let me = try XCTUnwrap(entries.first { $0.pid == getpid() }, "scanner must see its own process")
        XCTAssertTrue(me.isProtected, "EcoCore must never throttle itself")
        XCTAssertTrue(entries.allSatisfy { $0.uid == getuid() })
        XCTAssertTrue(entries.allSatisfy { $0.pid > 1 })
        XCTAssertTrue(entries.allSatisfy { !$0.path.isEmpty })
    }
}