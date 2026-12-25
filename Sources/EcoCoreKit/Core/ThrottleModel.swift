import Foundation

/// Token-bucket limiter that keeps a foreground app group at or below the throughput of
/// `cores` CPU cores.
///
/// Every tick the caller passes the CPU time the group consumed since the previous tick.
/// `tick` returns `true` when the group should be suspended for the next interval.
public struct CoreThrottleModel: Sendable, Equatable {
    public private(set) var debtMs: Double
    public let cores: Double
    public let maxDebtMs: Double
    public let epsilonMs: Double

    public init(cores: Double = 1.0, maxDebtMs: Double = 800, epsilonMs: Double = 0.05) {
        self.cores = max(0.05, cores)
        self.maxDebtMs = max(0, maxDebtMs)
        self.epsilonMs = epsilonMs
        self.debtMs = 0
    }

    public mutating func reset() {
        debtMs = 0
    }

    @discardableResult
    public mutating func tick(cpuDeltaMs: Double, elapsedMs: Double) -> Bool {
        guard elapsedMs > 0 else { return debtMs > epsilonMs }
        let budget = elapsedMs * cores
        let delta = max(0, cpuDeltaMs)
        debtMs = max(0, debtMs + delta - budget)
        debtMs = min(debtMs, maxDebtMs)
        return debtMs > epsilonMs
    }
}