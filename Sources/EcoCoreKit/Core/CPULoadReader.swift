import Foundation
import Darwin

public struct CoreSample: Sendable, Equatable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var isEfficiency: Bool
    /// 0...1 usage over the last sampling window.
    public var usage: Double

    public init(index: Int, isEfficiency: Bool, usage: Double) {
        self.index = index
        self.isEfficiency = isEfficiency
        self.usage = usage
    }
}

public struct CPULoadSample: Sendable, Equatable {
    public var cores: [CoreSample]
    public var overall: Double

    public init(cores: [CoreSample], overall: Double) {
        self.cores = cores
        self.overall = overall
    }
}

/// Reads per-core CPU usage via host_processor_info. No root required.
public final class CPULoadReader {
    private var previous: [UInt32] = []
    private var previousCount = 0
    private let lock = NSLock()

    public init() {}

    public func sample(topology: CoreTopology) -> CPULoadSample {
        lock.lock()
        defer { lock.unlock() }

        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard kr == KERN_SUCCESS, let info else {
            return CPULoadSample(cores: [], overall: 0)
        }
        let n = Int(cpuCount)
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let ticks = UnsafeRawPointer(info).bindMemory(to: UInt32.self, capacity: n * 4)
        let userState = Int(CPU_STATE_USER)
        let systemState = Int(CPU_STATE_SYSTEM)
        let idleState = Int(CPU_STATE_IDLE)
        let niceState = Int(CPU_STATE_NICE)

        var current = [UInt32](repeating: 0, count: n * 4)
        for i in 0..<(n * 4) { current[i] = ticks[i] }

        let effSet = Set(topology.efficiencyIndices)
        let havePrev = previousCount == n && previous.count == n * 4
        var samples: [CoreSample] = []
        samples.reserveCapacity(n)
        var totalBusy: UInt64 = 0
        var totalAll: UInt64 = 0

        for i in 0..<n {
            var usage = 0.0
            if havePrev {
                let base = i * 4
                let busy0 = previous[base + userState] &+ previous[base + systemState] &+ previous[base + niceState]
                let busy1 = current[base + userState] &+ current[base + systemState] &+ current[base + niceState]
                let dBusy = UInt64(busy1 &- busy0)
                let dIdle = UInt64(current[base + idleState] &- previous[base + idleState])
                let dTotal = dBusy + dIdle
                if dTotal > 0 {
                    usage = min(1, max(0, Double(dBusy) / Double(dTotal)))
                }
                totalBusy &+= dBusy
                totalAll &+= dTotal
            }
            samples.append(CoreSample(index: i, isEfficiency: effSet.contains(i), usage: usage))
        }

        let overall = totalAll > 0 ? Double(totalBusy) / Double(totalAll) : 0
        previous = current
        previousCount = n
        return CPULoadSample(cores: samples, overall: overall)
    }
}