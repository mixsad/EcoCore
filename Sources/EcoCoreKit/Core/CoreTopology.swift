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
    /// Physical cores (differs from `totalCores` on hyper-threaded Intel Macs, where
    /// `totalCores` counts logical CPUs so it matches the per-CPU sampler).
    public let physicalCores: Int

    public init(
        chipName: String,
        totalCores: Int,
        performanceCores: Int,
        efficiencyCores: Int,
        efficiencyIndices: [Int],
        performanceIndices: [Int],
        physicalCores: Int? = nil
    ) {
        self.chipName = chipName
        self.totalCores = totalCores
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.efficiencyIndices = efficiencyIndices
        self.performanceIndices = performanceIndices
        self.physicalCores = max(1, min(totalCores, physicalCores ?? totalCores))
    }

    public static func current() -> CoreTopology {
        let logical = Sysctl.int64("hw.ncpu")
            ?? Sysctl.int64("hw.logicalcpu")
            ?? Int64(ProcessInfo.processInfo.activeProcessorCount)
        let total = max(1, Int(logical))
        let chip = Sysctl.string("machdep.cpu.brand_string") ?? "Apple Silicon"

        // Read every performance level the kernel exposes (hw.nperflevels). Level 0 is the
        // performance cluster; any further levels are efficiency clusters. This keeps future
        // chips with more than two cluster types working without a model table.
        let levelCount = max(1, Int(Sysctl.int64("hw.nperflevels") ?? 2))
        var levels: [Int] = []
        for index in 0..<min(levelCount, 8) {
            if let count = Sysctl.int64("hw.perflevel\(index).physicalcpu"), count > 0 {
                levels.append(Int(count))
            }
        }
        let split = splitPerfLevels(levels, totalLogical: total)
        let perf = split.performance
        let eff = split.efficiency

        guard eff > 0, eff < total else {
            // Symmetric CPU (Intel Mac, VM, or unknown layout): every logical CPU is
            // treated as a performance core.
            let physical = Int(Sysctl.int64("hw.physicalcpu") ?? Int64(total))
            return CoreTopology(
                chipName: chip,
                totalCores: total,
                performanceCores: total,
                efficiencyCores: 0,
                efficiencyIndices: [],
                performanceIndices: Array(0..<total),
                physicalCores: max(1, min(total, physical))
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
            performanceIndices: perfIdx,
            physicalCores: max(1, min(total, perf + eff))
        )
    }

    /// Maps raw `hw.perflevel*` physical core counts to performance / efficiency counts.
    /// Level 0 is performance, all remaining levels are efficiency; symmetric layouts
    /// (fewer than two positive levels) fall back to treating every logical CPU as performance.
    public static func splitPerfLevels(
        _ levels: [Int],
        totalLogical: Int
    ) -> (performance: Int, efficiency: Int) {
        let positive = levels.filter { $0 > 0 }
        guard positive.count >= 2 else {
            return (max(1, totalLogical), 0)
        }
        return (positive[0], positive.dropFirst().reduce(0, +))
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
                )?.takeRetainedValue(),
                let idRef = IORegistryEntryCreateCFProperty(
                    current, "logical-cpu-id" as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue() as? Data,
                idRef.count == 4
            else { continue }

            let type: String
            if let data = typeRef as? Data {
                type = String(decoding: data.filter { $0 != 0 }, as: UTF8.self)
            } else if let text = typeRef as? String {
                type = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                continue
            }
            guard type == "E" else { continue }
            let id = idRef.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            result.append(Int(id))
        }
        return result.sorted()
    }
}