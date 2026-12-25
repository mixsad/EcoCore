import Foundation

/// Crash-safe shutdown hook shared between the app delegate and the dashboard model.
public final class EcoLifecycle: @unchecked Sendable {
    public static let shared = EcoLifecycle()
    private let lock = NSLock()
    private var handler: (() -> Void)?

    private init() {}

    public func setShutdownHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    public func shutdown() {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        handler?()
    }
}