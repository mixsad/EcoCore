import SwiftUI

/// Visual language for EcoCore.
///
/// The panel itself is content on the system's own (Liquid Glass) popover surface.
/// Brand color is reserved for status indicators and the single selected mode action.
enum EcoTheme {
    /// Deep emerald used for the selected mode's prominent glass tint and key indicators.
    static let brand = Color(red: 0.07, green: 0.63, blue: 0.46)
    /// Lighter mint used for data visualisation strokes on dark and light surfaces.
    static let brandSoft = Color(red: 0.18, green: 0.80, blue: 0.60)
    static let amber = Color(red: 0.92, green: 0.49, blue: 0.11)
    static let amberSoft = Color(red: 0.99, green: 0.65, blue: 0.28)
    static let slate = Color(red: 0.45, green: 0.52, blue: 0.60)
    static let memory = Color(red: 0.36, green: 0.58, blue: 0.95)

    static let panelWidth: CGFloat = 400
    static let version = "1.2.0"

    /// Tint for prominent controls (selected mode button).
    static func tint(for mode: EcoMode) -> Color {
        switch mode {
        case .off: return slate
        case .efficiency: return brand
        case .extreme: return amber
        }
    }

    /// Lighter tone for data visualisation (ring, sparkline, core bars).
    static func glow(for mode: EcoMode) -> Color {
        switch mode {
        case .off: return Color.primary.opacity(0.62)
        case .efficiency: return brandSoft
        case .extreme: return amberSoft
        }
    }
}