import Foundation
import Darwin
import AppKit
import CProc

/// One process owned by the current user.
public struct ProcessEntry: Sendable, Identifiable, Equatable {
    public let pid: pid_t
    public let ppid: pid_t
    public let uid: uid_t
    public let path: String
    public let name: String
    public let bundlePath: String?
    public let bundleIdentifier: String?
    public let displayName: String
    public let isSystemPath: Bool
    public let isProtected: Bool
    public var id: pid_t { pid }

    public init(
        pid: pid_t,
        ppid: pid_t,
        uid: uid_t,
        path: String,
        name: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        displayName: String,
        isSystemPath: Bool,
        isProtected: Bool
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.path = path
        self.name = name
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.isSystemPath = isSystemPath
        self.isProtected = isProtected
    }
}

/// A group of processes belonging to the same `.app` bundle (helpers included).
public struct AppGroup: Sendable, Identifiable, Equatable {
    public let id: String
    public let bundlePath: String?
    public let bundleIdentifier: String?
    public let displayName: String
    public let pids: [pid_t]
    public var isApplication: Bool { bundlePath != nil }

    public init(id: String, bundlePath: String?, bundleIdentifier: String?, displayName: String, pids: [pid_t]) {
        self.id = id
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.pids = pids
    }
}

public struct FrontmostApp: Sendable, Equatable {
    public let bundlePath: String?
    public let pid: pid_t
    public let name: String?

    public init(bundlePath: String?, pid: pid_t, name: String?) {
        self.bundlePath = bundlePath
        self.pid = pid
        self.name = name
    }
}

/// Enumerates user-owned processes and groups them by `.app` bundle.
public final class ProcessScanner {
    private struct BundleInfo {
        var identifier: String?
        var displayName: String
    }

    private var bundleCache: [String: BundleInfo] = [:]
    private let myPID: pid_t = getpid()
    private let myUID: uid_t = getuid()
    private let myBundlePath: String?
    private let myResponsible: pid_t

    public init() {
        let mainPath = Bundle.main.bundlePath
        myBundlePath = ProcessScanner.appBundlePath(in: mainPath.hasSuffix("/") ? mainPath : mainPath + "/")
        myResponsible = ec_responsible_pid(getpid())
    }

    /// Extracts the outermost `.app` bundle path from an executable path.
    /// Example: `/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper`
    /// → `/Applications/Google Chrome.app`.
    public static func appBundlePath(in path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        var prefix = ""
        for component in components {
            prefix += "/" + component
            if component.hasSuffix(".app") { return prefix }
        }
        return nil
    }

    private static func isSystemExecutablePath(_ path: String) -> Bool {
        let prefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/Library/Developer/"]
        return prefixes.contains { path.hasPrefix($0) }
    }

    /// Apple apps under /Applications (including cryptexed Safari) are user-facing and manageable.
    /// CoreServices apps (Finder, Dock, WindowServer-adjacent helpers) stay protected.
    private static func isProtectedSystemBundle(_ bundlePath: String) -> Bool {
        if bundlePath.contains("/Applications/") { return false }
        return bundlePath.hasPrefix("/System/") || bundlePath.hasPrefix("/Library/Apple/")
    }

    /// Decides whether a scanned process must never be throttled or frozen.
    /// System helpers that merely *belong to* a user app through the responsibility API
    /// (e.g. `/System/.../XPCServices/com.apple.SafariPlatformSupport.Helper` launched for a
    /// third-party app) are protected: they live outside that app's bundle and can sit at a
    /// naturally low priority that `setpriority` cannot promote back, so touching them would
    /// leave a permanent residual. Apple apps whose executable really lives inside their own
    /// bundle (including cryptexed Safari) remain manageable.
    ///
    /// XPC services bundled inside otherwise-manageable apps are protected too (for example
    /// Safari's SandboxBroker and DoubaoWork's McpService/McpHelperWorker). They manage their
    /// own QoS and naturally return to background priority after startup. `setpriority(0)`
    /// can report success while the priority readback stays at 4, which would leave EcoCore
    /// retrying an XPC helper forever and keep a stale restore record after every mode is off.
    static func isProtectedEntry(execPath: String, bundlePath: String?, ownApp: Bool) -> Bool {
        if ownApp { return true }
        if isXPCServiceExecutable(execPath) { return true }
        let systemExec = isSystemExecutablePath(execPath)
        if systemExec {
            let prefix = bundlePath.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
            let insideBundle = prefix.map { execPath.hasPrefix($0) } ?? false
            if !insideBundle { return true }
        }
        if let bundlePath {
            return isProtectedSystemBundle(bundlePath)
        }
        return false
    }

    /// True for executables nested inside an `.xpc` service, including XPC helper workers that
    /// live below the service bundle's `Contents/Helpers` directory rather than next to it.
    static func isXPCServiceExecutable(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: true).contains { $0.hasSuffix(".xpc") }
    }

    private func info(forBundleAt path: String) -> BundleInfo {
        if let cached = bundleCache[path] { return cached }
        var identifier: String?
        var display = (path as NSString).lastPathComponent
        if display.hasSuffix(".app") { display = String(display.dropLast(4)) }
        let plistPath = path + "/Contents/Info.plist"
        if let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any] {
            identifier = dict["CFBundleIdentifier"] as? String
            if let name = dict["CFBundleDisplayName"] as? String, !name.isEmpty {
                display = name
            } else if let name = dict["CFBundleName"] as? String, !name.isEmpty {
                display = name
            }
        }
        let info = BundleInfo(identifier: identifier, displayName: display)
        bundleCache[path] = info
        return info
    }

    private func executablePath(for pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        let len = buffer.withUnsafeMutableBufferPointer { bufferPointer in
            ec_pidpath(pid, bufferPointer.baseAddress, UInt32(bufferPointer.count))
        }
        guard len > 0 else { return "" }
        return String(cString: buffer)
    }

    public func scan() -> [ProcessEntry] {
        var capacity = 8192
        var pids = [pid_t](repeating: 0, count: capacity)
        var count = 0
        while true {
            let n = pids.withUnsafeMutableBufferPointer { buffer in
                ec_list_pids(buffer.baseAddress, Int32(buffer.count))
            }
            count = Int(n)
            if count < capacity || capacity >= 65536 { break }
            capacity *= 2
            pids = [pid_t](repeating: 0, count: capacity)
        }
        guard count > 0 else { return [] }

        var entries: [ProcessEntry] = []
        entries.reserveCapacity(count)
        var responsiblePathCache: [pid_t: String] = [:]

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 1 { continue }
            var bsd = ec_bsdinfo_t()
            guard ec_bsdinfo(pid, &bsd) == 0, bsd.uid == myUID else { continue }
            let execPath = executablePath(for: pid)
            guard !execPath.isEmpty else { continue }

            let responsible = ec_responsible_pid(pid)
            let directBundle = ProcessScanner.appBundlePath(in: execPath)
            var bundlePath = directBundle
            if bundlePath == nil, responsible != pid, responsible > 1 {
                let responsiblePath: String
                if let cached = responsiblePathCache[responsible] {
                    responsiblePath = cached
                } else {
                    responsiblePath = executablePath(for: responsible)
                    responsiblePathCache[responsible] = responsiblePath
                }
                if !responsiblePath.isEmpty {
                    bundlePath = ProcessScanner.appBundlePath(in: responsiblePath)
                }
            }

            var bundleIdentifier: String?
            var displayName = (execPath as NSString).lastPathComponent
            if let bundlePath {
                let bundleInfo = info(forBundleAt: bundlePath)
                bundleIdentifier = bundleInfo.identifier
                displayName = bundleInfo.displayName
            }

            let systemExec = ProcessScanner.isSystemExecutablePath(execPath)
            let ownApp = pid == myPID || responsible == myPID || (myBundlePath != nil && bundlePath == myBundlePath)
            let isProtected = ProcessScanner.isProtectedEntry(
                execPath: execPath,
                bundlePath: bundlePath,
                ownApp: ownApp
            )

            entries.append(ProcessEntry(
                pid: pid,
                ppid: bsd.ppid,
                uid: bsd.uid,
                path: execPath,
                name: (execPath as NSString).lastPathComponent,
                bundlePath: bundlePath,
                bundleIdentifier: bundleIdentifier,
                displayName: displayName,
                isSystemPath: systemExec,
                isProtected: isProtected
            ))
        }
        return entries
    }

    /// Groups manageable processes by owning `.app` bundle. Loose CLI processes form singleton groups.
    public func groups(from entries: [ProcessEntry]) -> [AppGroup] {
        var grouped: [String: (bundlePath: String?, identifier: String?, displayName: String, pids: [pid_t])] = [:]
        for entry in entries where !entry.isProtected {
            let key = entry.bundlePath ?? "cli:\(entry.pid)"
            if var existing = grouped[key] {
                existing.pids.append(entry.pid)
                grouped[key] = existing
            } else {
                grouped[key] = (
                    entry.bundlePath,
                    entry.bundleIdentifier,
                    entry.bundlePath != nil ? entry.displayName : entry.name,
                    [entry.pid]
                )
            }
        }
        return grouped.map { key, value in
            AppGroup(
                id: key,
                bundlePath: value.bundlePath,
                bundleIdentifier: value.identifier,
                displayName: value.displayName,
                pids: value.pids.sorted()
            )
        }.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Current frontmost application. Reads NSWorkspace, so call from the main thread
    /// (or use `FrontmostTracker`, which the engine polls from its private queue).
    public static func systemFrontmost() -> FrontmostApp? {
        frontmostApp(from: NSWorkspace.shared.frontmostApplication)
    }

    static func frontmostApp(from app: NSRunningApplication?) -> FrontmostApp? {
        guard let app else { return nil }
        let urlPath = app.bundleURL?.resolvingSymlinksInPath().path
        var bundlePath: String?
        if let urlPath {
            bundlePath = appBundlePath(in: urlPath.hasSuffix("/") ? urlPath : urlPath + "/") ?? urlPath
        }
        return FrontmostApp(bundlePath: bundlePath, pid: app.processIdentifier, name: app.localizedName)
    }
}

/// Main-thread-updated cache of the frontmost application. The engine reads `snapshot` from
/// its own queue, which avoids blocking the main thread inside a tick (and therefore removes
/// any deadlock window for synchronous mode-off / shutdown).
public final class FrontmostTracker: @unchecked Sendable {
    public static let shared = FrontmostTracker()
    private let lock = NSLock()
    private var cached: FrontmostApp?
    private var observer: NSObjectProtocol?
    private var started = false

    private init() {}

    public var snapshot: FrontmostApp? {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    /// Call on the main thread once (idempotent).
    public func start() {
        if Thread.isMainThread {
            installIfNeeded()
        } else {
            DispatchQueue.main.async { [weak self] in self?.installIfNeeded() }
        }
    }

    private func installIfNeeded() {
        guard !started else { return }
        started = true
        refresh()
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.store(app ?? NSWorkspace.shared.frontmostApplication)
        }
    }

    /// Main thread only. Cheap enough to call once per dashboard tick as a safety refresh.
    public func refresh() {
        guard Thread.isMainThread else { return }
        store(NSWorkspace.shared.frontmostApplication)
    }

    private func store(_ app: NSRunningApplication?) {
        guard let resolved = ProcessScanner.frontmostApp(from: app) else { return }
        lock.lock()
        cached = resolved
        lock.unlock()
    }
}
