import Foundation
import Darwin

/// A single reading of physical memory usage and pressure.
public struct MemorySnapshot: Sendable, Equatable {
    public var totalBytes: UInt64
    public var usedBytes: UInt64
    public var appBytes: UInt64
    public var wiredBytes: UInt64
    public var compressedBytes: UInt64
    public var cachedBytes: UInt64
    public var swapUsedBytes: UInt64
    public var swapTotalBytes: UInt64
    /// 1 = normal, 2 = warning, 4 = critical (kern.memorystatus_vm_pressure_level).
    public var pressureLevel: Int
    /// Composite 0...1 gauge used for the UI.
    public var pressure: Double
    /// Free memory percentage reported by kern.memorystatus_level.
    public var kernelFreePercent: Int?

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        pressureLevel: Int,
        pressure: Double,
        kernelFreePercent: Int?
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedBytes = cachedBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.pressureLevel = pressureLevel
        self.pressure = pressure
        self.kernelFreePercent = kernelFreePercent
    }

    public static let zero = MemorySnapshot(
        totalBytes: 0,
        usedBytes: 0,
        appBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        cachedBytes: 0,
        swapUsedBytes: 0,
        swapTotalBytes: 0,
        pressureLevel: 1,
        pressure: 0,
        kernelFreePercent: nil
    )
}

public enum MemoryReader {
    public static func read() -> MemorySnapshot? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize)
        let total = ProcessInfo.processInfo.physicalMemory

        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let appPages = internalPages > purgeable ? internalPages - purgeable : 0
        let app = appPages * ps
        let wired = UInt64(stats.wire_count) * ps
        let compressed = UInt64(stats.compressor_page_count) * ps
        let cached = (UInt64(stats.external_page_count) + purgeable) * ps
        let used = min(total, app + wired + compressed)

        let level = Int(Sysctl.int32("kern.memorystatus_vm_pressure_level") ?? 1)
        let kernelFree = Sysctl.int32("kern.memorystatus_level").map { Int($0) }
        let swap = Sysctl.swapUsage()

        let usedFraction = total > 0 ? Double(used) / Double(total) : 0
        let swapFraction = swap.total > 0 ? Double(swap.used) / Double(swap.total) : 0
        let levelBias: Double = level >= 4 ? 0.45 : (level == 2 ? 0.2 : 0)
        let pressure = min(1, max(usedFraction * 0.75, levelBias + swapFraction * 0.3))

        return MemorySnapshot(
            totalBytes: total,
            usedBytes: used,
            appBytes: app,
            wiredBytes: wired,
            compressedBytes: compressed,
            cachedBytes: cached,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            pressureLevel: level,
            pressure: pressure,
            kernelFreePercent: kernelFree
        )
    }
}