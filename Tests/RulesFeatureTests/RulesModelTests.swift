import CleanEngine
import CleanFeature
import Foundation
import TestSupport
import Testing

@testable import RulesFeature

@MainActor @Suite(.serialized) struct RulesModelTests {
    private func world() throws -> AppWorld {
        let world = try AppWorld()
        try AppWorld.write(
            world.root, "custom/my-logs/rule.yaml",
            """
            id: my.logs
            name: Old app logs
            version: 1
            category: caches
            description: My logs.
            safety: safe
            find:
              paths: [~/Library/Logs/MyApp]
            """)
        return world
    }

    private func model(_ world: AppWorld) -> RulesModel {
        var config = world.config
        config.custom = world.root.appendingPathComponent("custom")
        return RulesModel(config: config)
    }

    @Test func rowsSayWhereTheyLookAndDetailsWhatTheyNeverRemove() async throws {
        let world = try world()
        let model = model(world)
        model.reload(findings: [])

        #expect(model.rules.first { $0.id == "my.logs" }?.looksIn == "~/Library/Logs/MyApp")
        #expect(model.rules.first { $0.id == "dev.nextjs.build-output" }?.looksIn == ".next next to next.config.mjs")
        let detail = try #require(await model.detail(for: "dev.nextjs.build-output"))
        #expect(detail.places == [".next next to next.config.mjs"])
        #expect(detail.neverRemoves == ["When a program is working in the project"])
    }

    @Test func listsAllRulesWithSources() throws {
        let world = try world()
        let model = model(world)

        model.reload(findings: [])

        #expect(model.rules.count == 4)
        #expect(model.rules.first { $0.id == "my.logs" }?.source == "Custom")
        #expect(model.rules.first { $0.id == "caches.bun.install-cache" }?.source == "Built-in")
    }

    @Test func sortingByWhatIsFoundPutsMatchesFirst() async throws {
        let world = try world()
        let clean = CleanModel(config: world.config, state: world.busyState)
        await clean.scan()
        let model = model(world)

        model.reload(findings: clean.groups.flatMap(\.findings) + clean.kept)
        model.sort = .found

        let ids = model.sections.flatMap(\.rows).map(\.id)
        #expect(Set(ids.prefix(3)) == ["dev.nextjs.build-output", "caches.bun.install-cache", "dev.android.avds"])
        #expect(model.sections.count == 1, "one list, no category headings")
    }

    @Test func byCategoryYourRulesHaveTheirOwnSection() throws {
        let world = try world()
        let model = model(world)
        model.reload(findings: [])

        model.sort = .category

        #expect(model.sections.last?.title == "Yours")
        #expect(model.sections.last?.rows.map(\.id) == ["my.logs"])
        #expect(model.sections.first?.title == "Developer")
    }

    @Test func searchMatchesNameAndID() throws {
        let world = try world()
        let model = model(world)
        model.reload(findings: [])

        model.search = "bun"
        #expect(model.visible.map(\.id) == ["caches.bun.install-cache"])
        model.search = "Next.js"
        #expect(model.visible.map(\.id) == ["dev.nextjs.build-output"])
    }

    @Test func detailHasYAMLAndFixtureResults() async throws {
        let world = try world()
        try AppWorld.write(
            world.root, "rules/app-caches/bun-install-cache/fixtures/finds.yaml",
            """
            files:
              - .bun/install/cache/a.js
            expect:
              found: [.bun/install/cache]
            """)
        let model = model(world)
        model.reload(findings: [])

        let detail = try #require(await model.detail(for: "caches.bun.install-cache"))

        #expect(detail.yaml.contains("id: caches.bun.install-cache"))
        #expect(detail.fixturesPassed == 1)
        #expect(detail.fixturesTotal == 1)
        #expect(detail.file.path.hasSuffix("rules/app-caches/bun-install-cache/rule.yaml"))
    }

    @Test func turningARuleOffAndOnSavesIt() throws {
        let world = try world()
        let rules = model(world)
        rules.reload(findings: [])
        #expect(rules.rules.first { $0.id == "my.logs" }?.isOn == true)

        rules.setRule("my.logs", on: false)

        #expect(rules.rules.first { $0.id == "my.logs" }?.isOn == false)
        #expect(Settings.load(from: world.config.settingsURL).rulesOff == ["my.logs"])

        rules.setRule("my.logs", on: true)

        #expect(rules.rules.first { $0.id == "my.logs" }?.isOn == true)
        let saved = Settings.load(from: world.config.settingsURL)
        #expect(saved.rulesOff?.contains("my.logs") != true)
    }

    @Test func editCopyMakesYourOwnRuleAndTurnsTheBuiltInOneOff() throws {
        let world = try world()
        let model = model(world)
        model.reload(findings: [])

        let file = try #require(model.editCopy(of: "caches.bun.install-cache"))

        #expect(file.path.hasPrefix(world.root.appendingPathComponent("custom").path))
        let copy = try #require(model.rules.first { $0.id == "caches.bun.install-cache.copy" })
        #expect(copy.source == "Custom")
        #expect(copy.isOn)
        #expect(model.rules.first { $0.id == "caches.bun.install-cache" }?.isOn == false)
        #expect(model.errors.isEmpty)
    }

    @Test func editCopyTwiceOpensTheSameCopy() throws {
        let world = try world()
        let model = model(world)
        model.reload(findings: [])

        let first = try #require(model.editCopy(of: "caches.bun.install-cache"))
        try "# edited\n".appending(String(contentsOf: first, encoding: .utf8)).write(to: first, atomically: true, encoding: .utf8)
        let second = try #require(model.editCopy(of: "caches.bun.install-cache"))

        #expect(first == second)
        #expect(try String(contentsOf: second, encoding: .utf8).hasPrefix("# edited"))
    }

    @Test func detailPointsAtTheLocalRuleFile() async throws {
        let world = try world()
        let model = model(world)
        model.reload(findings: [])

        let builtIn = try #require(await model.detail(for: "caches.bun.install-cache"))
        let yours = try #require(await model.detail(for: "my.logs"))

        #expect(builtIn.file.path.hasSuffix("rules/app-caches/bun-install-cache/rule.yaml"))
        #expect(FileManager.default.fileExists(atPath: builtIn.file.path))
        #expect(
            yours.file.resolvingSymlinksInPath() == world.root.appendingPathComponent("custom/my-logs/rule.yaml").resolvingSymlinksInPath())
    }
}
