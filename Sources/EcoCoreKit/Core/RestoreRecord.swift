import Foundation

/// One process EcoCore demoted or stopped, persisted so the next launch can undo it after a
/// SIGKILL. `startTime` guards against pid reuse.
struct RestoreRecord: Codable, Equatable {
    var pid: pid_t
    /// Microseconds since the epoch.
    var startTime: UInt64
    /// When EcoCore demoted it (microseconds since the epoch); nil if it was only ever stopped,
    /// in which case its priority is not ours to change.
    var demotedAt: UInt64?

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EcoCore/restore-record.json")
    }

    /// A missing or damaged file simply means there is nothing to recover.
    static func load(from url: URL) -> [pid_t: RestoreRecord] {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([RestoreRecord].self, from: data)
        else { return [:] }
        return Dictionary(list.map { ($0.pid, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// Atomic replace; an empty set removes the file.
    static func save(_ records: [pid_t: RestoreRecord], to url: URL) throws {
        if records.isEmpty {
            do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
            return
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let list = records.values.sorted { $0.pid < $1.pid }
        try JSONEncoder().encode(list).write(to: url, options: .atomic)
    }
}
