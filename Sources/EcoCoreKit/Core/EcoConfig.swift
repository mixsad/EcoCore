import Foundation

/// Optional user configuration stored at `~/.config/ecocore/config.json`.
public struct EcoConfig: Codable, Sendable, Equatable {
    /// Bundle identifiers that should never be frozen in extreme mode.
    public var freezeWhitelistBundleIDs: [String]
    /// Bundle identifiers that should never be demoted to the efficiency cores.
    public var neverDemoteBundleIDs: [String]

    public init(freezeWhitelistBundleIDs: [String] = [], neverDemoteBundleIDs: [String] = []) {
        self.freezeWhitelistBundleIDs = freezeWhitelistBundleIDs
        self.neverDemoteBundleIDs = neverDemoteBundleIDs
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ecocore/config.json")
    }

    public static func load(from url: URL = EcoConfig.defaultURL) -> EcoConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(EcoConfig.self, from: data)
        else { return EcoConfig() }
        return config
    }
}

/// Built-in exemptions that keep extreme mode safe for terminals and calls.
public enum Exemptions {
    public static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp",
        "net.kovidgoyal.kitty", "org.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper",
        "com.github.wez.wezterm", "com.raphaelamorim.rio", "org.tabby", "com.termius-dmg.mac"
    ]

    public static let terminalNameHints = [
        "Terminal", "iTerm", "Warp", "kitty", "Alacritty", "Ghostty", "WezTerm", "Hyper", "Tabby", "Termius"
    ]

    public static let callBundleIDs: Set<String> = [
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2",
        "com.tencent.meeting", "com.tencent.meeting.x",
        "com.bytedance.macos.feishu", "com.bytedance.feishu", "com.electron.lark",
        "com.apple.FaceTime", "com.tencent.xinWeChat", "com.tencent.qq",
        "com.apple.MobileSMS", "com.discordapp.Discord", "com.hnc.Discord",
        "com.slack.Slack", "com.tinyspeck.slackmacgap", "com.skype.Skype",
        "com.webex.meeting", "com.cisco.webexmeetingsapp"
    ]

    public static func isTerminal(bundleIdentifier: String?, displayName: String?) -> Bool {
        if let id = bundleIdentifier, terminalBundleIDs.contains(id) { return true }
        if let name = displayName {
            return terminalNameHints.contains { name.localizedCaseInsensitiveContains($0) }
        }
        return false
    }

    /// Third-party input methods: freezing one blocks typing in every app.
    public static func isInputMethod(bundlePath: String?) -> Bool {
        guard let bundlePath else { return false }
        return ["/Library/Input Methods/", NSHomeDirectory() + "/Library/Input Methods/"]
            .contains { bundlePath.hasPrefix($0) }
    }

    public static func isCallApp(bundleIdentifier: String?) -> Bool {
        guard let id = bundleIdentifier else { return false }
        return callBundleIDs.contains(id)
    }
}