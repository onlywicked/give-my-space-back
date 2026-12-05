import CleanEngine
import Foundation
import RuleFormat
import TestSupport
import Testing

@testable import CleanFeature

/// A broken settings file, as left by a crash or a hand edit, never crashes Clean: it scans with what it can read, and
/// an age that is not one is ignored.
@MainActor @Suite struct SettingsFuzzTests {
    @Test func aBrokenSettingsFileNeverCrashesAScan() async throws {
        var fuzz = Fuzz(seed: 53)
        let world = try AppWorld()
        var settings = Settings()
        settings.rulesOff = ["dev.android.avds"]
        settings.ruleAges = ["dev.nextjs.build-output": "30d"]
        settings.projectRoots = [world.root.appendingPathComponent("code").path]
        try settings.save(to: world.config.settingsURL)
        let valid = try String(contentsOf: world.config.settingsURL, encoding: .utf8)
        for _ in 0..<max(20, Fuzz.rounds / 5) {
            let text = fuzz.bool() ? fuzz.mutate(valid) : fuzz.string()
            try text.write(to: world.config.settingsURL, atomically: true, encoding: .utf8)
            let model = CleanModel(config: world.config, state: world.busyState, ollama: { nil })
            await model.scan()
            #expect(model.phase == .results || model.phase == .ready, "\(model.phase)")
            for finding in model.groups.flatMap(\.findings) {
                #expect(finding.path.hasPrefix(world.root.path) || finding.path.hasPrefix("/private" + world.root.path), "\(finding.path)")
            }
        }
    }

    @Test func anyAgeTextIsReadAsAnAgeOrRefused() {
        var fuzz = Fuzz(seed: 59)
        for _ in 0..<Fuzz.rounds * 10 {
            let text = fuzz.bool() ? fuzz.mutate(fuzz.pick(["30d", "2w", "6mo", "1y", "12h"])) : fuzz.string(maxPieces: 4)
            _ = try? RuleDuration(parsing: text)
        }
    }
}
