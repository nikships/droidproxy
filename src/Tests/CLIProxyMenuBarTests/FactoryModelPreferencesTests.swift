import XCTest
@testable import CLIProxyMenuBar

final class FactoryModelPreferencesTests: XCTestCase {
    func testDisabledModelSlugsPersistAndCanBeReenabled() {
        let suiteName = "FactoryModelPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(FactoryModelPreferences.isEnabled(slug: "opus-5-6", in: defaults))

        FactoryModelPreferences.setEnabled(false, slug: "opus-5-6", in: defaults)
        XCTAssertFalse(FactoryModelPreferences.isEnabled(slug: "opus-5-6", in: defaults))
        XCTAssertEqual(FactoryModelPreferences.disabledModelSlugs(in: defaults), ["opus-5-6"])

        FactoryModelPreferences.setEnabled(true, slug: "opus-5-6", in: defaults)
        XCTAssertTrue(FactoryModelPreferences.isEnabled(slug: "opus-5-6", in: defaults))
        XCTAssertTrue(FactoryModelPreferences.disabledModelSlugs(in: defaults).isEmpty)
    }

    func testSettingsModelsExcludeDisabledModelSlugs() {
        let entries = DroidProxyModelCatalog.settingsModels(
            providerIsEnabled: { $0 == "claude" },
            disabledModelSlugs: ["opus-5-6"]
        )
        let ids = Set(entries.compactMap { $0["id"] as? String })

        XCTAssertFalse(ids.contains("custom:droidproxy:opus-5-6"))
        XCTAssertTrue(ids.contains("custom:droidproxy:fable-5-2"))
    }

    func testAstraAndSolReplacementsKeepOptOutsAndCanBeReenabled() {
        let suiteName = "FactoryModelPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set([" gpt-6-astra ", "gpt-6.1-sol", "gpt-6.2-sol", "gpt-6-luna"],
                     forKey: FactoryModelPreferences.disabledModelSlugsKey)

        XCTAssertEqual(FactoryModelPreferences.disabledModelSlugs(in: defaults),
                       ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"])
        let entries = DroidProxyModelCatalog.settingsModels(
            providerIsEnabled: { $0 == "codex" },
            disabledModelSlugs: FactoryModelPreferences.disabledModelSlugs(in: defaults)
        )
        XCTAssertEqual(entries.compactMap { $0["model"] as? String }, ["gpt-6.1-terra"])

        for slug in ["gpt-6.3-astra", "gpt-6.2-sol"] {
            XCTAssertFalse(FactoryModelPreferences.isEnabled(slug: slug, in: defaults))
            FactoryModelPreferences.setEnabled(true, slug: slug, in: defaults)
            XCTAssertTrue(FactoryModelPreferences.isEnabled(slug: slug, in: defaults))
        }
        XCTAssertEqual(FactoryModelPreferences.disabledModelSlugs(in: defaults), ["gpt-6-luna"])
    }

    func testGpt62AstraOptOutFollowsGpt63Astra() {
        let suiteName = "FactoryModelPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["gpt-6.2-astra"], forKey: FactoryModelPreferences.disabledModelSlugsKey)

        XCTAssertEqual(FactoryModelPreferences.disabledModelSlugs(in: defaults), ["gpt-6.3-astra"])
        XCTAssertFalse(FactoryModelPreferences.isEnabled(slug: "gpt-6.3-astra", in: defaults))
    }

    func testClaude55OptOutsFollowClaude56() {
        let suiteName = "FactoryModelPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["opus-5-5", "sonnet-5-5"], forKey: FactoryModelPreferences.disabledModelSlugsKey)

        XCTAssertEqual(FactoryModelPreferences.disabledModelSlugs(in: defaults), ["opus-5-6", "sonnet-5-6"])
        let entries = DroidProxyModelCatalog.settingsModels(
            providerIsEnabled: { $0 == "claude" },
            disabledModelSlugs: FactoryModelPreferences.disabledModelSlugs(in: defaults)
        )
        let ids = Set(entries.compactMap { $0["id"] as? String })
        XCTAssertFalse(ids.contains("custom:droidproxy:opus-5-6"))
        XCTAssertFalse(ids.contains("custom:droidproxy:sonnet-5-6"))
        XCTAssertTrue(ids.contains("custom:droidproxy:fable-5-2"))
    }
}
