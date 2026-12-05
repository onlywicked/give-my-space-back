import Foundation
import TestSupport
import Testing

@testable import RuleFormat

@Suite struct RuleLoaderTests {
    @Test func loadsPackLayout() throws {
        let tmp = try TempDir()
        try tmp.write("rules/developer/nextjs-build-output/rule.yaml", ruleYAML(id: "dev.nextjs.build-output"))
        try tmp.write("rules/developer/nextjs-build-output/fixtures/finds.yaml", "description: x")
        try tmp.write("rules/developer/rust-target/rule.yaml", ruleYAML(id: "dev.rust.target"))

        let result = RuleLoader.load(packs: tmp.path("rules"), custom: nil)

        #expect(result.errors.isEmpty)
        #expect(result.rules.map(\.rule.id).sorted() == ["dev.nextjs.build-output", "dev.rust.target"])
        let next = try #require(result.rules.first { $0.rule.id == "dev.nextjs.build-output" })
        #expect(next.source == .pack("rules"))
        #expect(next.fixtures.map(\.lastPathComponent) == ["finds.yaml"])
    }

    @Test func folderMustMatchCategoryAndSlug() throws {
        let tmp = try TempDir()
        try tmp.write("rules/caches/nextjs-build-output/rule.yaml", ruleYAML(id: "dev.nextjs.build-output"))
        try tmp.write("rules/developer/wrong-name/rule.yaml", ruleYAML(id: "dev.rust.target"))

        let result = RuleLoader.load(packs: tmp.path("rules"), custom: nil)

        #expect(result.rules.isEmpty)
        #expect(result.errors.count == 2)
        #expect(result.errors.allSatisfy { $0.message.contains("folder") })
    }

    @Test func customFolderLoadsWithoutFixtures() throws {
        let tmp = try TempDir()
        try tmp.write("custom/my-cache/rule.yaml", ruleYAML(id: "my.cache", category: "caches", find: "  paths: [~/Library/Caches/x]"))

        let result = RuleLoader.load(packs: nil, custom: tmp.path("custom"))

        #expect(result.errors.isEmpty)
        #expect(result.rules.map(\.source) == [.custom])
        #expect(result.rules.first?.fixtures.isEmpty == true)
    }

    @Test func duplicateIdAcrossSourcesFails() throws {
        let tmp = try TempDir()
        let pack = try tmp.write("rules/developer/nextjs-build-output/rule.yaml", ruleYAML(id: "dev.nextjs.build-output"))
        let custom = try tmp.write("custom/mine/rule.yaml", ruleYAML(id: "dev.nextjs.build-output"))

        let result = RuleLoader.load(packs: tmp.path("rules"), custom: tmp.path("custom"))

        #expect(result.rules.isEmpty)
        #expect(result.errors.count == 1)
        let message = try #require(result.errors.first?.message)
        #expect(message.contains(pack.path) && message.contains(custom.path))
    }

    @Test func oneBadFileDoesNotHideOthers() throws {
        let tmp = try TempDir()
        try tmp.write("rules/developer/nextjs-build-output/rule.yaml", ruleYAML(id: "dev.nextjs.build-output"))
        try tmp.write("rules/developer/rust-target/rule.yaml", "id: dev.rust.target\nname: broken\n")

        let result = RuleLoader.load(packs: tmp.path("rules"), custom: nil)

        #expect(result.rules.map(\.rule.id) == ["dev.nextjs.build-output"])
        #expect(result.errors.count == 1)
    }

    @Test func missingFoldersLoadNothing() {
        let result = RuleLoader.load(packs: URL(fileURLWithPath: "/nonexistent-gmsb"), custom: URL(fileURLWithPath: "/nonexistent-gmsb-2"))
        #expect(result.rules.isEmpty && result.errors.isEmpty)
    }
}
