import Platform
import Testing

@testable import Maintenance

@Suite struct SpotlightRulesTests {
    @Test func onlyRulesNamingAnAppThatIsGoneAreOrphans() {
        let rules = [
            "Custom.relatedContents", "com.apple.AppStore", "com.example.gone", "com.example.here", "System.iphoneApps", "not an id",
        ]
        let orphans = SpotlightRules.orphans(in: rules) { $0 == "com.example.here" }
        #expect(orphans == ["com.example.gone"])
    }

    @Test func removingThemKeepsEveryOtherRuleInOrder() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "prune-spotlight-rules" })
        let stored = LockedArray<[String]>([["com.example.gone", "Custom.relatedContents", "com.example.here"]])
        var env = MaintenanceEnvironment.live
        env.spotlightRules = { stored.values[0] }
        env.setSpotlightRules = { rules in
            stored.set(0, rules)
            return true
        }
        env.appInstalled = { $0 == "com.example.here" }
        #expect(MaintenanceChecks.check(task, env) == .found("1 found"))
        let result = SpotlightRules.prune(taskID: task.id, env)
        #expect(stored.values[0] == ["Custom.relatedContents", "com.example.here"])
        #expect(result == MaintenanceResult(taskID: task.id, succeeded: true, message: "Removed 1"))
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
    }
}

@Suite struct LegacyOverridesTests {
    @Test func appSleepOffAndSkippedImageChecksAreFoundAndRestored() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "restore-legacy-overrides" })
        let set = LockedArray<String>(["NSAppSleepDisabled", "skip-verify-remote"])
        var env = MaintenanceEnvironment.live
        env.legacyOverrides = { set.values }
        env.clearLegacyOverrides = { names in
            set.removeAll(where: { names.contains($0) })
            return true
        }
        #expect(MaintenanceChecks.check(task, env) == .found("2 found"))
        let result = LegacyOverrides.restore(taskID: task.id, env)
        #expect(set.values.isEmpty)
        #expect(result.succeeded)
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
    }
}
