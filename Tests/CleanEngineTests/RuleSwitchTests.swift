import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

@Suite struct RuleSwitchTests {
    private let offRule = ruleYAML(
        id: "custom.off-by-default", category: "caches", find: "  paths: [~/.bun/install/cache]", extra: "enabled: false")

    private func config(_ world: World, settings: Settings) throws -> EngineConfig {
        let settingsURL = world.home.path("support/settings.json")
        try settings.save(to: settingsURL)
        return EngineConfig(
            home: world.home.url, packs: world.home.path("rules"), custom: world.home.path("custom"),
            projectRoots: [world.home.path("code")], settingsURL: settingsURL, cacheURL: world.home.path("cache/last-scan.json"))
    }

    @Test func ruleOffByDefaultIsNotScanned() throws {
        let world = try World(extraRules: [offRule])
        let ids = try config(world, settings: Settings()).scanRules().map(\.rule.id)
        #expect(!ids.contains("custom.off-by-default"))
        #expect(ids.contains("caches.bun.install-cache"))
    }

    @Test func ruleTurnedOnInSettingsIsScanned() throws {
        let world = try World(extraRules: [offRule])
        let settings = Settings(rulesOn: ["custom.off-by-default"])
        #expect(try config(world, settings: settings).scanRules().map(\.rule.id).contains("custom.off-by-default"))
    }

    @Test func ruleTurnedOffInSettingsIsNotScanned() throws {
        let world = try World()
        let settings = Settings(rulesOff: ["caches.bun.install-cache"])
        #expect(!(try config(world, settings: settings).scanRules().map(\.rule.id).contains("caches.bun.install-cache")))
    }

    @Test func settingsWithoutRuleSwitchesStillLoad() throws {
        let world = try World()
        try world.home.write("support/settings.json", #"{"removalMode":"delete"}"#)
        #expect(Settings.load(from: world.home.path("support/settings.json")).removalMode == .delete)
    }

    @Test func anAgeChosenForARuleIsWhatEveryLoadUses() throws {
        let aged = ruleYAML(
            id: "custom.old-chats", category: "caches", find: "  paths: [~/.bun/install/cache]\n  older-than: 90d", extra: "enabled: false")
        let world = try World(extraRules: [aged])
        var settings = Settings(rulesOn: ["custom.old-chats"])
        settings.ruleAges = ["custom.old-chats": "30d"]
        let config = try config(world, settings: settings)

        let loaded = try #require(config.loadRules().rules.first { $0.rule.id == "custom.old-chats" })
        let scanned = try #require(config.scanRules().first { $0.rule.id == "custom.old-chats" })

        #expect(loaded.rule.modifiers.olderThan == RuleDuration(seconds: 30 * 86_400), "removal checks the same age the scan used")
        #expect(scanned.rule.modifiers.olderThan == RuleDuration(seconds: 30 * 86_400))
    }
}
