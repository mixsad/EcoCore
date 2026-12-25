import Foundation

/// The three operating modes of EcoCore.
public enum EcoMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// No intervention; system default scheduling.
    case off
    /// Every manageable user process is moved to the efficiency cores. Display refresh rate and
    /// brightness are never touched.
    case efficiency
    /// Efficiency-core clamp + background app freezing (with a heartbeat pulse) + a one-core
    /// token-bucket throttle on the frontmost app.
    case extreme

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .off: return "关闭"
        case .efficiency: return "能效核心"
        case .extreme: return "极致单核"
        }
    }

    public var title: String {
        switch self {
        case .off: return "关闭"
        case .efficiency: return "仅能效核心"
        case .extreme: return "极致省电 · 单核"
        }
    }

    public var symbol: String {
        switch self {
        case .off: return "power"
        case .efficiency: return "leaf.fill"
        case .extreme: return "bolt.fill"
        }
    }

    public var menuBarSymbol: String {
        switch self {
        case .off: return "leaf"
        case .efficiency: return "leaf.fill"
        case .extreme: return "bolt.fill"
        }
    }

    public var summary: String {
        switch self {
        case .off:
            return "系统默认调度，未接管任何进程"
        case .efficiency:
            return "所有用户进程压入能效核心，保留高刷与亮度"
        case .extreme:
            return "后台应用冻结，前台限速至单核，保留高刷与亮度"
        }
    }
}