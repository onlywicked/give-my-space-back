import Foundation
import RuleFormat
import TestSupport
import Testing

@testable import RuleTesting

/// The examples in docs/rules.md are what contributors copy, so they must pass.
@Suite struct DocsExampleTests {
    @Test func docsFixtureExamplePasses() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let doc = try String(contentsOf: repo.appendingPathComponent("docs/rules.md"), encoding: .utf8)
        let blocks = doc.components(separatedBy: "```yaml\n").dropFirst().map { $0.components(separatedBy: "```")[0] }
        let rule = try #require(blocks.first { $0.contains("id: dev.nextjs.build-output") })
        let fixture = try #require(blocks.first { $0.contains("expect:") })

        let tmp = try TempDir()
        try tmp.write("rules/developer/nextjs-build-output/rule.yaml", rule)
        try tmp.write("rules/developer/nextjs-build-output/fixtures/docs.yaml", fixture)
        let loaded = RuleLoader.load(packs: tmp.path("rules"), custom: nil)
        #expect(loaded.errors.isEmpty, "\(loaded.errors)")
        let loadedRule = try #require(loaded.rules.first)
        let result = try #require(try FixtureRunner.run(loadedRule).first)
        #expect(result.passed, "\(result.diff)")
    }
}
