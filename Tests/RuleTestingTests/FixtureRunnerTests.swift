import Foundation
import RuleFormat
import TestSupport
import Testing

@testable import RuleTesting

private let nextjsRule = """
    id: dev.nextjs.build-output
    name: Next.js build output
    version: 3
    category: developer
    description: Next.js build output.
    safety: safe
    rebuild: next build
    find:
      directory: .next
      next-to-any: [next.config.js, next.config.mjs, next.config.ts]
    keep-if:
      - git-tracked
      - in-use
      - opened-within: 7d
    """

private let docsFixture = """
    description: finds .next next to next.config.mjs, keeps a project opened today
    roots: [code]
    files:
      - path: code/site/next.config.mjs
        modified: 30d
      - path: code/site/.next/cache/a.bin
        size: 1MB
      - path: code/site/package.json
        modified: 30d
      - path: code/fresh/next.config.mjs
        modified: 1d
      - code/fresh/.next/cache/b.bin
    git:
      - repo: code/site
        track: [next.config.mjs, package.json]
    expect:
      found:
        - code/site/.next
      kept:
        - path: code/fresh/.next
          reason: opened-within
    """

@Suite struct FixtureRunnerTests {
    private func load(_ fixture: String) throws -> (LoadedRule, TempDir) {
        let tmp = try TempDir()
        try tmp.write("rules/developer/nextjs-build-output/rule.yaml", nextjsRule)
        try tmp.write("rules/developer/nextjs-build-output/fixtures/basic.yaml", fixture)
        let rule = try #require(RuleLoader.load(packs: tmp.path("rules"), custom: nil).rules.first)
        return (rule, tmp)
    }

    @Test func fixtureFindsAndKeeps() throws {
        let (rule, tmp) = try load(docsFixture)
        _ = tmp
        let results = try FixtureRunner.run(rule)
        #expect(results.count == 1)
        #expect(results.first?.passed == true, "\(results.first?.diff ?? [])")
    }

    @Test func fixtureReportsDiffOnMismatch() throws {
        let wrong = docsFixture.replacingOccurrences(of: "    - code/site/.next\n", with: "    - code/elsewhere/.next\n")
        let (rule, tmp) = try load(wrong)
        _ = tmp
        let result = try #require(try FixtureRunner.run(rule).first)
        #expect(result.passed == false)
        #expect(result.diff.contains { $0.contains("code/elsewhere/.next") })
        #expect(result.diff.contains { $0.contains("code/site/.next") })
    }

    @Test func fixtureGitTrackRespected() throws {
        let tracked =
            docsFixture
            .replacingOccurrences(
                of: "track: [next.config.mjs, package.json]", with: "track: [next.config.mjs, package.json, .next/cache/a.bin]"
            )
            .replacingOccurrences(
                of: "  found:\n    - code/site/.next\n  kept:\n",
                with: "  found: []\n  kept:\n    - path: code/site/.next\n      reason: git-tracked\n")
        let (rule, tmp) = try load(tracked)
        _ = tmp
        let result = try #require(try FixtureRunner.run(rule).first)
        #expect(result.passed, "\(result.diff)")
    }

    @Test func fixtureProcessesKeepInUse() throws {
        let busy =
            docsFixture
            .replacingOccurrences(of: "expect:", with: "processes:\n  cwds: [code/site]\nexpect:")
            .replacingOccurrences(
                of: "  found:\n    - code/site/.next\n  kept:\n",
                with: "  found: []\n  kept:\n    - path: code/site/.next\n      reason: in-use\n")
        let (rule, tmp) = try load(busy)
        _ = tmp
        let result = try #require(try FixtureRunner.run(rule).first)
        #expect(result.passed, "\(result.diff)")
    }

    @Test func fixtureRejectsEscapingPaths() throws {
        let victimName = "gmsb-escape-\(UUID().uuidString).txt"
        let victim = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(victimName)
        for bad in [
            "files:\n  - ../\(victimName)", "files:\n  - /../../\(victimName)", "git:\n  - repo: ../x", "roots: [../..]",
            "processes:\n  cwds: [../x]",
        ] {
            let (rule, tmp) = try load("description: x\n\(bad)\nexpect:\n  found: []\n")
            _ = tmp
            #expect(throws: (any Error).self, "\(bad)") { try FixtureRunner.run(rule) }
        }
        #expect(!FileManager.default.fileExists(atPath: victim.path))
    }

    @Test func aSystemPathInAFixtureIsMadeInTheFakeRootNeverOnTheRealDisk() throws {
        let name = "gmsb-root-\(UUID().uuidString).txt"
        let (rule, tmp) = try load("description: x\nfiles:\n  - /tmp/\(name)\nexpect:\n  found: []\n")
        _ = tmp
        _ = try FixtureRunner.run(rule)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/\(name)"))
        #expect(!FileManager.default.fileExists(atPath: "/private/tmp/\(name)"))
    }

    @Test func fixtureCreatesWorktrees() throws {
        let tmp = try TempDir()
        try tmp.write(
            "rules/ai-tools/claude-worktrees/rule.yaml",
            """
            id: ai.claude.worktrees
            name: Claude Code worktrees
            version: 1
            category: ai-tools
            description: Worktrees.
            safety: safe
            find:
              project-paths: [.claude/worktrees/*]
            keep-if:
              - uncommitted-changes
              - unique-commits
            """)
        try tmp.write(
            "rules/ai-tools/claude-worktrees/fixtures/f.yaml",
            """
            roots: [code]
            files:
              - code/app/README.md
            git:
              - repo: code/app
                track: [README.md]
                worktrees:
                  - path: code/app/.claude/worktrees/done
                  - path: code/app/.claude/worktrees/wip
                    dirty: true
            expect:
              found: [code/app/.claude/worktrees/done]
              kept:
                - path: code/app/.claude/worktrees/wip
                  reason: uncommitted-changes
            """)
        let rule = try #require(RuleLoader.load(packs: tmp.path("rules"), custom: nil).rules.first)
        let result = try #require(try FixtureRunner.run(rule).first)
        #expect(result.passed, "\(result.diff)")
    }

    @Test func invalidFixtureThrows() throws {
        let (rule, tmp) = try load("description: x\nfiles: 3\n")
        _ = tmp
        #expect(throws: (any Error).self) { try FixtureRunner.run(rule) }
    }
}
