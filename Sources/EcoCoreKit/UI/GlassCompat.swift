import AppKit
import SwiftUI

struct EcoBackdrop: View {
    var body: some View {
        Canvas { context, size in
            var grid = Path()
            for x in stride(from: CGFloat(0), to: size.width, by: 18) {
                grid.move(to: .init(x: x, y: 0))
                grid.addLine(to: .init(x: x, y: size.height))
            }
            for y in stride(from: CGFloat(0), to: size.height, by: 18) {
                grid.move(to: .init(x: 0, y: y))
                grid.addLine(to: .init(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(EcoTheme.muted.opacity(0.10)), lineWidth: 0.55)
        }
        .background(EcoTheme.paper)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A MenuBarExtra may keep its content alive off screen. Observe the actual hosting window
/// instead of scanning every application window once a second or guessing by panel size.
struct PanelVisibility: NSViewRepresentable {
    var changed: (Bool) -> Void

    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.changed = changed
        return view
    }
    func updateNSView(_ view: Observer, context: Context) { view.changed = changed }

    final class Observer: NSView {
        var changed: ((Bool) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMoveNotification,
                             NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                             NSWindow.didChangeScreenNotification] {
                    center.addObserver(self, selector: #selector(report), name: name, object: window)
                }
            }
            report()
        }
        @objc private func report() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let visible = self.window.map { window in
                    window.isVisible && window.occlusionState.contains(.visible)
                        && NSScreen.screens.contains { $0.frame.intersects(window.frame) }
                } ?? false
                self.changed?(visible)
            }
        }
    }
}
