import Foundation

/// Which tier of Mac the engine is running on. Used for display and for choosing
/// conservative defaults; the actual scheduling parameters come from the live core topology.
public enum ChipTier: String, Codable, Sendable, Equatable, CaseIterable {
    case base
    case pro
    case max
    case ultra
    case intel
    case unknown

    public var label: String {
        switch self {
        case .base: return "基础款"
        case .pro: return "Pro"
        case .max: return "Max"
        case .ultra: return "Ultra"
        case .intel: return "Intel"
        case .unknown: return "通用"
        }
    }
}

/// Scheduling parameters derived from the machine's actual core topology.
///
/// Every Mac gets a profile that is safe for its layout: machines with more efficiency
/// cores get a more relaxed scan and heartbeat cadence, machines without an efficiency
/// cluster (Intel) fall back to background QoS, freezing and single-core throttling.
public struct StrategyProfile: Sendable, Equatable, Codable {
    /// Short human-readable name, e.g. "双核能效簇策略".
    public let name: String
    public let performanceCores: Int
    public let efficiencyCores: Int
    public let supportsEfficiencyCluster: Bool
    /// CPU-time budget for the frontmost app in extreme mode. Always 1.0 core equivalent.
    public let foregroundBudgetCores: Double
    /// Maximum throttle debt before the foreground app is suspended for a tick.
    public let maxDebtMs: Double
    /// How often the process list is rescanned while a mode is active.
    public let scanInterval: Double
    /// Heartbeat period for frozen background apps (extreme mode).
    public let heartbeatPeriod: Double
    /// How long a frozen app is resumed during each heartbeat pulse.
    public let heartbeatPulse: Double
    /// One-line explanation of what the efficiency mode does on this machine.
    public let efficiencyNote: String
    /// One-line explanation of what the extreme mode does on this machine.
    public let extremeNote: String
    /// What this profile recommends for day-to-day battery use.
    public let recommendation: String

    public init(
        name: String,
        performanceCores: Int,
        efficiencyCores: Int,
        supportsEfficiencyCluster: Bool,
        foregroundBudgetCores: Double,
        maxDebtMs: Double,
        scanInterval: Double,
        heartbeatPeriod: Double,
        heartbeatPulse: Double,
        efficiencyNote: String,
        extremeNote: String,
        recommendation: String
    ) {
        self.name = name
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.supportsEfficiencyCluster = supportsEfficiencyCluster
        self.foregroundBudgetCores = foregroundBudgetCores
        self.maxDebtMs = maxDebtMs
        self.scanInterval = scanInterval
        self.heartbeatPeriod = heartbeatPeriod
        self.heartbeatPulse = heartbeatPulse
        self.efficiencyNote = efficiencyNote
        self.extremeNote = extremeNote
        self.recommendation = recommendation
    }

    /// Builds a strategy from real core counts rather than from a hard-coded model list,
    /// so future M-series chips inherit sensible behaviour automatically.
    public static func make(
        performanceCores: Int,
        efficiencyCores: Int,
        tier: ChipTier,
        totalMemoryBytes: UInt64
    ) -> StrategyProfile {
        let p = max(0, performanceCores)
        let e = max(0, efficiencyCores)
        let total = max(1, p + e)
        let hasE = e > 0

        let name: String
        if hasE {
            switch e {
            case 6...: name = "宽能效簇策略"
            case 4...5: name = "四核能效簇策略"
            case 2...3: name = "双核能效簇策略"
            default: name = "单能效簇策略"
            }
        } else if tier == .intel {
            name = "后台 QoS 策略"
        } else {
            name = "通用后台策略"
        }

        let heartbeatPeriod: Double
        let heartbeatPulse: Double
        if hasE {
            switch e {
            case 6...: heartbeatPeriod = 1.6; heartbeatPulse = 0.16
            case 4...5: heartbeatPeriod = 1.4; heartbeatPulse = 0.15
            case 2...3: heartbeatPeriod = 1.2; heartbeatPulse = 0.15
            default: heartbeatPeriod = 1.0; heartbeatPulse = 0.14
            }
        } else {
            heartbeatPeriod = 1.0
            heartbeatPulse = 0.12
        }

        let scanInterval: Double = total >= 12 ? 1.5 : 2.0

        let efficiencyNote: String
        let extremeNote: String
        let recommendation: String
        if hasE {
            if e >= 4 {
                efficiencyNote = "全部用户进程压入 \(e) 个能效核，P 核留给系统"
                extremeNote = "后台应用冻结 · 前台限制为 1 核当量 · 音频时自动暂缓"
                recommendation = "能效核充足，日常离电优先用能效核心；长文阅读再切极致单核"
            } else if e == 2 {
                efficiencyNote = "全部用户进程压入 2 个能效核，前台响应仍即时"
                extremeNote = "后台应用冻结 · 前台限制为 1 核当量 · 音频时自动暂缓"
                recommendation = "能效簇只有 2 核：轻办公用能效核心，多后台或纯阅读切极致单核"
            } else {
                efficiencyNote = "全部用户进程压入单个能效核"
                extremeNote = "后台应用冻结 · 前台限制为 1 核当量"
                recommendation = "能效簇很小，建议以极致单核为主"
            }
        } else if tier == .intel {
            efficiencyNote = "无独立能效簇：以后台 QoS 降低调度优先级"
            extremeNote = "后台应用冻结 · 前台限制为 1 核当量"
            recommendation = "Intel 机型物理收益有限，建议使用极致单核的冻结与限速"
        } else {
            efficiencyNote = "未检测到能效簇：以后台 QoS 降低调度优先级"
            extremeNote = "后台应用冻结 · 前台限制为 1 核当量"
            recommendation = "按实际核心拓扑运行；优先使用极致单核"
        }

        return StrategyProfile(
            name: name,
            performanceCores: p,
            efficiencyCores: e,
            supportsEfficiencyCluster: hasE,
            foregroundBudgetCores: 1.0,
            maxDebtMs: 800,
            scanInterval: scanInterval,
            heartbeatPeriod: heartbeatPeriod,
            heartbeatPulse: heartbeatPulse,
            efficiencyNote: efficiencyNote,
            extremeNote: extremeNote,
            recommendation: recommendation
        )
    }
}

/// Everything EcoCore detects about the host Mac.
public struct HardwareProfile: Sendable, Equatable {
    public let chipName: String
    /// "M1"…"M5", "Intel", or "Unknown".
    public let family: String
    public let tier: ChipTier
    public let totalCores: Int
    /// Physical core count; equal to `totalCores` except on hyper-threaded Intel Macs.
    public let physicalCores: Int
    public let performanceCores: Int
    public let efficiencyCores: Int
    public let memoryBytes: UInt64
    public let osVersion: String
    public let strategy: StrategyProfile

    public init(
        chipName: String,
        family: String,
        tier: ChipTier,
        performanceCores: Int,
        efficiencyCores: Int,
        memoryBytes: UInt64,
        osVersion: String,
        physicalCores: Int? = nil,
        strategy: StrategyProfile? = nil
    ) {
        self.chipName = chipName
        self.family = family
        self.tier = tier
        self.totalCores = max(1, performanceCores + efficiencyCores)
        self.physicalCores = max(1, min(self.totalCores, physicalCores ?? self.totalCores))
        self.performanceCores = max(0, performanceCores)
        self.efficiencyCores = max(0, efficiencyCores)
        self.memoryBytes = memoryBytes
        self.osVersion = osVersion
        self.strategy = strategy ?? StrategyProfile.make(
            performanceCores: performanceCores,
            efficiencyCores: efficiencyCores,
            tier: tier,
            totalMemoryBytes: memoryBytes
        )
    }

    /// Classifies a CPU brand string without assuming a fixed list of models.
    /// Examples: "Apple M1 Pro" → ("M1", .pro), "Apple M4 Max" → ("M4", .max),
    /// "Apple M5" → ("M5", .base), "Intel(R) Core(TM) i9" → ("Intel", .intel).
    public static func classify(chipName: String, efficiencyCores: Int) -> (family: String, tier: ChipTier) {
        let upper = chipName.uppercased()
        if upper.contains("INTEL") || upper.contains("X86") {
            return ("Intel", .intel)
        }
        if let range = upper.range(of: "M[0-9]+", options: .regularExpression) {
            let family = String(upper[range])
            let tier: ChipTier
            if upper.contains("ULTRA") {
                tier = .ultra
            } else if upper.contains("MAX") {
                tier = .max
            } else if upper.contains("PRO") {
                tier = .pro
            } else {
                tier = .base
            }
            return (family, tier)
        }
        if efficiencyCores > 0 { return ("Unknown", .unknown) }
        return ("Unknown", .intel)
    }

    /// Reads the live machine.
    public static func current(
        topology: CoreTopology = .current(),
        memoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
        osVersion: String? = nil
    ) -> HardwareProfile {
        let classified = classify(chipName: topology.chipName, efficiencyCores: topology.efficiencyCores)
        let os = osVersion
            ?? Sysctl.string("kern.osproductversion").map { "macOS \($0)" }
            ?? ProcessInfo.processInfo.operatingSystemVersionString
        return HardwareProfile(
            chipName: topology.chipName,
            family: classified.family,
            tier: classified.tier,
            performanceCores: topology.performanceCores,
            efficiencyCores: topology.efficiencyCores,
            memoryBytes: memoryBytes,
            osVersion: os,
            physicalCores: topology.physicalCores
        )
    }

    /// "Apple M1 Pro · 8P + 2E" (stable machine-readable summary used by tests and benchmarks)
    public var coreSummary: String {
        if efficiencyCores > 0 {
            return "\(performanceCores)P + \(efficiencyCores)E"
        }
        return "\(physicalCores) 核"
    }

    /// Localized core layout, e.g. "8P + 2E · 10 核" / "8P + 2E · 10 cores".
    public var localizedCoreSummary: String {
        if efficiencyCores > 0 {
            return L10n.format("hardware.peSummary", performanceCores, efficiencyCores, totalCores)
        }
        if totalCores > physicalCores {
            return L10n.format("hardware.coresThreads", physicalCores, totalCores)
        }
        return L10n.format("hardware.coresNoCluster", totalCores)
    }

    /// Localized name of the selected strategy for the panel header.
    public var localizedStrategyName: String {
        if efficiencyCores > 0 {
            switch efficiencyCores {
            case 6...: return L10n.t("strategy.wide")
            case 4...5: return L10n.t("strategy.quad")
            case 2...3: return L10n.t("strategy.dual")
            default: return L10n.t("strategy.single")
            }
        }
        return tier == .intel ? L10n.t("strategy.intelQoS") : L10n.t("strategy.generic")
    }

    /// "32 GB" (whole-GB configurations such as 8 GB Macs still read "8 GB")
    public var memorySummary: String {
        guard memoryBytes > 0 else { return L10n.t("hardware.memoryUnknown") }
        let gb = Double(memoryBytes) / 1_073_741_824.0
        if gb >= 10 || abs(gb.rounded() - gb) < 0.05 {
            return String(format: "%.0f GB", gb)
        }
        return String(format: "%.1f GB", gb)
    }
}