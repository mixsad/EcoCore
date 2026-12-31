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
        case .off: return L10n.t("mode.off.short")
        case .efficiency: return L10n.t("mode.efficiency.short")
        case .extreme: return L10n.t("mode.extreme.short")
        }
    }

    public var title: String {
        switch self {
        case .off: return L10n.t("mode.off.title")
        case .efficiency: return L10n.t("mode.efficiency.title")
        case .extreme: return L10n.t("mode.extreme.title")
        }
    }

    public var symbol: String {
        switch self {
        case .off: return "leaf"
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
            return L10n.t("mode.off.summary")
        case .efficiency:
            return L10n.t("mode.efficiency.summary")
        case .extreme:
            return L10n.t("mode.extreme.summary")
        }
    }
}