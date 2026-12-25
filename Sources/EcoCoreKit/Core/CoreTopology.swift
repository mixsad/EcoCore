import Foundation
import IOKit

/// Describes the heterogeneous CPU layout (performance + efficiency clusters).
public struct CoreTopology: Sendable, Equatable {
    public let chipName: String
    public let totalCores: Int
    public let performanceCores: Int
    public let efficiencyCores: Int
    /// Indices into the per-CPU counters returned by `host_processor_info`.
    public let efficiencyIndices: [Int]
    public let performanceIndices: [Int]

    public init(
        chipName: String,
        totalCores: Int,
        performanceCores: Int,
        efficiencyCores: Int,
        efficiencyIndices: [Int],
        performanceIndices: [Int]
    ) {
        self.chipName = chipName
        self.totalCores = totalCores
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.efficiencyIndices = efficiencyIndices
        self.performanceIndices = performanceIndices
    }

    public static func current() -> CoreTopology {
        let total = Int(Sysctl.int64("hw.ncpu") ?? Int64(ProcessInfo.processInfo.activeProcessorCount))
        let perf = Int(Sysctl.int64("hw.perflevel0.physicalcpu") ?? Int64(total))
        let eff = Int(Sysctl.int64("hw.perflevel1.physicalcpu") ?? 0)
        let chip = Sysctl.string("machdep.cpu.brand_string") ?? "Apple Silicon"

        guard eff > 0, eff < total else {
            // Symmetric CPU (Intel Mac): everybody is a "performance" core.
            return CoreTopology(
                chipName: chip,
                totalCores: total,
                performanceCores: total,
                efficiencyCores: 0,
                efficiencyIndices: [],
                performanceIndices: Array(0..<total)
            )
        }

        var effIdx = deviceTreeEfficiencyIndices()
        if effIdx.count != eff {
            // Apple's device tree normally enumerates the E cluster first.
            effIdx = Array(0..<eff)
        }
        let effSet = Set(effIdx)
        let perfIdx = (0..<total).filter { !effSet.contains($0) }
        return CoreTopology(
            chipName: chip,
            totalCores: total,
            performanceCores: perf,
            efficiencyCores: eff,
            efficiencyIndices: effIdx.sorted(),
            performanceIndices: perfIdx
        )
    }

    /// Reads `IODeviceTree:/cpus` to find which logical CPU ids belong to the "E" cluster.
    private static func deviceTreeEfficiencyIndices() -> [Int] {
        var result: [Int] = []
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return result }
        defer { IOObjectRelease(root) }

        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(iterator) }

        var child = IOIteratorNext(iterator)
        while child != 0 {
            let current = child
            child = IOIteratorNext(iterator)
            defer { IOObjectRelease(current) }

            guard let typeRef = IORegistryEntryCreateCFProperty(
                    current, "cluster-type" as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue() as? Data,
                let idRef = IORegistryEntryCreateCFProperty(
                    current, "logical-cpu-id" as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue() as? Data,
                idRef.count == 4
            else { continue }

            let type = String(decoding: typeRef.filter { $0 != 0 }, as: UTF8.self)
            guard type == "E" else { continue }
            let id = idRef.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            result.append(Int(id))
        }
        return result.sorted()
    }
}