import XCTest
@testable import EcoCoreKit

final class LocalizationTests: XCTestCase {
    func testEverySupportedLanguageHasEveryKey() {
        for key in L10n.allKeys {
            for language in EcoLanguage.allCases {
                XCTAssertTrue(
                    L10n.hasKey(key, language: language),
                    "missing \(language.rawValue) translation for \(key)"
                )
                XCTAssertFalse(
                    L10n.string(key, language: language).isEmpty,
                    "empty \(language.rawValue) value for \(key)"
                )
            }
        }
    }

    func testEnglishStringsDoNotContainChineseCharacters() {
        for key in L10n.allKeys {
            let value = L10n.string(key, language: .en)
            XCTAssertNil(
                value.range(of: "[\\u4e00-\\u9fff]", options: .regularExpression),
                "English value for \(key) contains Chinese: \(value)"
            )
        }
    }

    func testLanguageResolution() {
        XCTAssertEqual(L10n.language(for: "zh-Hans-CN"), .zhHans)
        XCTAssertEqual(L10n.language(for: "zh-TW"), .zhHans)
        XCTAssertEqual(L10n.language(for: "en-US"), .en)
        XCTAssertEqual(L10n.language(for: "EN"), .en)
        // Unsupported languages fall back to English in `language`.
        XCTAssertNil(L10n.language(for: "ja-JP"))
    }

    func testRepresentativeTranslationsAndFormatting() {
        XCTAssertEqual(L10n.string("mode.efficiency.short", language: .en), "Efficiency")
        XCTAssertEqual(L10n.string("mode.efficiency.short", language: .zhHans), "能效核心")
        XCTAssertEqual(L10n.string("quit.title", language: .en), "Quit")
        XCTAssertEqual(L10n.string("quit.title", language: .zhHans), "退出")
        XCTAssertEqual(L10n.string("strategy.dual", language: .en), "Dual efficiency-cluster strategy")

        XCTAssertEqual(L10n.format("impact.managed", language: .en, 12), "12 processes managed")
        XCTAssertEqual(L10n.format("impact.managed", language: .zhHans, 12), "12 个进程已接管")
        XCTAssertEqual(L10n.format("impact.runtimePct", language: .en, 6.0), "+6% runtime")
        XCTAssertEqual(L10n.format("sched.rowA11y", language: .en, "P cores", 8), "P cores 8")
        XCTAssertEqual(L10n.format("menubar.a11y", language: .en, "Efficiency", 80), "EcoCore, Efficiency, 80% battery")
    }

    func testLocalizedHardwareSummaryFollowsLanguageStrings() {
        let profile = HardwareProfile.makeForTesting(chip: "Apple M1 Pro", p: 8, e: 2, memGB: 32)
        XCTAssertNotEqual(profile.localizedCoreSummary, profile.coreSummary, "localized summary includes a unit")
        XCTAssertEqual(profile.localizedStrategyName, L10n.t("strategy.dual"))
        XCTAssertEqual(
            L10n.string("hardware.peSummary", language: .en),
            "%dP + %dE · %d cores"
        )
        XCTAssertEqual(
            L10n.string("hardware.coresNoCluster", language: .zhHans),
            "%d 核 · 无独立能效簇"
        )
    }
}
