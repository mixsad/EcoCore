import SwiftUI
import AppKit
import EcoCoreKit

@main
struct EcoCoreApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: DashboardModel

    init() {
        let model = DashboardModel()
        model.start()
        _model = StateObject(wrappedValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            DashboardView(model: model) {
                model.shutdown()
                NSApp.terminate(nil)
            }
        } label: {
            MenuBarLabel(mode: model.mode, percentage: model.batteryPercentage, hasBattery: model.hasBattery)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    let mode: EcoMode
    let percentage: Double
    let hasBattery: Bool

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: mode.menuBarSymbol)
            if hasBattery {
                Text("\(Int(percentage.rounded()))%")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
        .help(L10n.format("menubar.help", mode.title))
        .accessibilityLabel(
            hasBattery
                ? L10n.format("menubar.a11y", mode.title, Int(percentage.rounded()))
                : L10n.format("menubar.a11yNoBattery", mode.title)
        )
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var terminateObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            EcoLifecycle.shared.shutdown()
        }
        installSignalHandlers()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        EcoLifecycle.shared.shutdown()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        EcoLifecycle.shared.shutdown()
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
            source.setEventHandler {
                EcoLifecycle.shared.shutdown()
                exit(EXIT_SUCCESS)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}