import XCTest
@testable import EcoCoreKit

final class EcoConfigTests: XCTestCase {
    func testMissingFileFallsBackToDefaults() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ecocore-missing-\(UUID().uuidString).json")
        let config = EcoConfig.load(from: url)
        XCTAssertEqual(config, EcoConfig())
    }

    func testRoundTripThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ecocore-config-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = EcoConfig(
            freezeWhitelistBundleIDs: ["com.example.keep"],
            neverDemoteBundleIDs: ["com.example.forever"]
        )
        try JSONEncoder().encode(original).write(to: url)
        XCTAssertEqual(EcoConfig.load(from: url), original)
    }

    func testBuiltInExemptions() {
        XCTAssertTrue(Exemptions.isTerminal(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal"))
        XCTAssertTrue(Exemptions.isTerminal(bundleIdentifier: nil, displayName: "iTerm2"))
        XCTAssertFalse(Exemptions.isTerminal(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome"))
        XCTAssertTrue(Exemptions.isCallApp(bundleIdentifier: "us.zoom.xos"))
        XCTAssertTrue(Exemptions.isCallApp(bundleIdentifier: "com.tencent.meeting"))
        XCTAssertFalse(Exemptions.isCallApp(bundleIdentifier: nil))
    }
}
