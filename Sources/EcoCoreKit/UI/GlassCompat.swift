import SwiftUI
import AppKit

// MARK: - Root backdrop

/// The popover window on macOS 26+ already provides the system Liquid Glass panel, so the
/// content paints nothing and lets the desktop show through. Reduce Transparency switches
/// to an opaque window background. Older systems get a standard Popover visual effect.
struct EcoBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Color.clear
            } else {
                VisualEffectBackdrop()
            }
            #else
            VisualEffectBackdrop()
            #endif
        }
    }
}

struct VisualEffectBackdrop: View {
    var body: some View {
        VisualEffectView(material: .popover, blendingMode: .behindWindow)
            .ignoresSafeArea()
    }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - GlassEffectContainer wrapper

/// Groups nearby glass controls so the system can blend and morph them together on macOS 26+.
struct EcoGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            content()
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: spacing, content: content)
            } else {
                content()
            }
            #else
            content()
            #endif
        }
    }
}

// MARK: - Circular glass button (quit)

extension View {
    /// Neutral interactive Liquid Glass in a circular shape on macOS 26+.
    func ecoGlassCircle(interactive: Bool = true) -> some View {
        modifier(EcoGlassCircleModifier(interactive: interactive))
    }
}

struct EcoGlassCircleModifier: ViewModifier {
    var interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Circle().fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(Circle().strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.45 : 0.14),
                    lineWidth: 0.75
                ))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular.interactive(interactive), in: Circle())
            } else {
                legacy(content)
            }
            #else
            legacy(content)
            #endif
        }
    }

    @ViewBuilder
    private func legacy(_ content: Content) -> some View {
        content
            .background(Circle().fill(.ultraThinMaterial))
            .overlay(Circle().strokeBorder(
                Color.primary.opacity(contrast == .increased ? 0.4 : 0.12),
                lineWidth: 0.75
            ))
    }
}

// MARK: - Glass pills (mode selector)

extension View {
    /// Selected mode gets regular glass tinted with the mode color; unselected modes get neutral
    /// regular glass. Both use the system `glassEffect(_:in:)` with an interactive capsule.
    func ecoGlassPill(selected: Bool, tint: Color) -> some View {
        modifier(EcoGlassPillModifier(selected: selected, tint: tint))
    }
}

struct EcoGlassPillModifier: ViewModifier {
    let selected: Bool
    let tint: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            solid(content)
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                if selected {
                    content.glassEffect(.regular.tint(tint).interactive(), in: Capsule())
                } else {
                    content.glassEffect(.regular.interactive(), in: Capsule())
                }
            } else {
                legacy(content)
            }
            #else
            legacy(content)
            #endif
        }
    }

    @ViewBuilder
    private func solid(_ content: Content) -> some View {
        if selected {
            content.background(Capsule().fill(tint))
        } else {
            content
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .overlay(Capsule().strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.45 : 0.12),
                    lineWidth: 0.75
                ))
        }
    }

    @ViewBuilder
    private func legacy(_ content: Content) -> some View {
        if selected {
            content.background(Capsule().fill(tint))
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.4 : 0.12),
                    lineWidth: 0.75
                ))
        }
    }
}