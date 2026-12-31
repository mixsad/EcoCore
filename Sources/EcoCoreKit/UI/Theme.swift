import SwiftUI
import AppKit

enum EcoTheme {
    private static func pair(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let paper = pair(0xFCF8EA, 0x252D2C)
    static let ink = pair(0x263B34, 0xF6EFD8)
    static let muted = pair(0x56685F, 0xB8CABD)
    static let accent = pair(0x267351, 0x94DCAF)
    static let warning = pair(0xA44826, 0xFFAC78)
    static let memory = pair(0x395F91, 0x99C7F2)
    static let mint = pair(0xBCE3BA, 0x325B48)
    static let honey = pair(0xFFDA87, 0x73492C)
    static let panelWidth: CGFloat = 414
    static let version = Bundle.main.bundleIdentifier == "app.ecocore.EcoCore"
        ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.1")
        : "1.4.1"

    static func tint(for mode: EcoMode) -> Color {
        switch mode {
        case .off: return muted
        case .efficiency: return accent
        case .extreme: return warning
        }
    }
}

/// Deliberately imperfect pen edges. Fixed control points keep the ink still during updates.
struct InkBox: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = min(9, h / 3)
        var p = Path()
        p.move(to: .init(x: r, y: 1))
        p.addQuadCurve(to: .init(x: w-r, y: 1.4), control: .init(x: w*0.57, y: -0.6))
        p.addQuadCurve(to: .init(x: w-1, y: r), control: .init(x: w, y: 0))
        p.addLine(to: .init(x: w-1.6, y: h-r))
        p.addQuadCurve(to: .init(x: w-r, y: h-1), control: .init(x: w, y: h))
        p.addQuadCurve(to: .init(x: r, y: h-1.5), control: .init(x: w*0.36, y: h+0.4))
        p.addQuadCurve(to: .init(x: 1.3, y: h-r), control: .init(x: 1, y: h))
        p.addLine(to: .init(x: 0.9, y: r))
        p.addQuadCurve(to: .init(x: r+3, y: 1), control: .init(x: 0, y: 0))
        return p
    }
}

struct PencilRule: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: 0, y: rect.midY))
        p.addQuadCurve(to: .init(x: rect.maxX, y: rect.midY-0.4),
                       control: .init(x: rect.width * 0.63, y: rect.midY + 1.2))
        return p
    }
}
