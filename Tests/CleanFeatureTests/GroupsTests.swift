import CleanEngine
import Foundation
import RuleFormat
import TestSupport
import Testing

@testable import CleanFeature

@Suite struct GroupsTests {
    @Test func systemGroupsSayTheyNeedThePassword() throws {
        let rule = try RuleDecoding.decode(
            yaml: """
                id: system.logs
                name: Old system logs
                version: 1
                category: system
                description: Old logs. macOS writes new ones.
                safety: safe
                admin: true
                find:
                  paths: ["/private/var/log/*.gz"]
                """, file: URL(fileURLWithPath: "/r/system/logs/rule.yaml"))
        let loaded = LoadedRule(
            rule: rule, source: .pack("rules"), file: URL(fileURLWithPath: "/r/system/logs/rule.yaml"), fixtures: [], yaml: "")
        let finding = Finding(ruleID: rule.id, source: "rules", path: "/private/var/log/a.gz", bytes: 10, safety: .safe, keptReason: nil)

        let group = try #require(Groups.make(findings: [finding], rules: [loaded]).first)

        #expect(group.needsPassword)
        #expect(group.checks.last == "Removed only after you give your password")
    }

    @MainActor @Test func systemItemsStartUnselectedSoCleaningDoesNotAlwaysAskForThePassword() throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        var system = FindingGroup(
            id: "system.logs", title: "Old system logs", detail: "", description: "", rebuild: nil, safety: .safe, category: .system,
            findings: [
                Finding(ruleID: "system.logs", source: "rules", path: "/private/var/log/a.gz", bytes: 1, safety: .safe, keptReason: nil)
            ])
        system.needsPassword = true
        let cache = FindingGroup(
            id: "caches.x", title: "Cache", detail: "", description: "", rebuild: nil, safety: .safe, category: .appCaches,
            findings: [Finding(ruleID: "caches.x", source: "rules", path: "/u/x", bytes: 1, safety: .safe, keptReason: nil)])
        model.groups = [system, cache]

        model.selectSafe()

        #expect(model.selected == Set(cache.findings.map(\.id)))
    }

    @MainActor @Test func aFolderScopeShowsAndChoosesOnlyWhatIsInsideIt() throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        var nodeModules = FindingGroup(
            id: "dev.node-modules", title: "Old node_modules", detail: "", description: "", rebuild: nil, safety: .safe,
            category: .developer,
            findings: [
                Finding(
                    ruleID: "dev.node-modules", source: "rules", path: "/u/code/site/node_modules", bytes: 5, safety: .safe, keptReason: nil
                ),
                Finding(
                    ruleID: "dev.node-modules", source: "rules", path: "/u/old/app/node_modules", bytes: 7, safety: .safe, keptReason: nil),
            ])
        nodeModules.location = "~/code"
        let cache = FindingGroup(
            id: "caches.x", title: "Cache", detail: "", description: "", rebuild: nil, safety: .safe, category: .appCaches,
            findings: [Finding(ruleID: "caches.x", source: "rules", path: "/u/Library/Caches/x", bytes: 1, safety: .safe, keptReason: nil)])
        model.groups = [nodeModules, cache]

        model.scope = URL(fileURLWithPath: "/u/code")

        #expect(model.groups.map(\.id) == ["dev.node-modules"])
        #expect(model.groups.first?.bytes == 5)
        #expect(model.groups.first?.location == "~/code", "everything else about the group stays")
        model.selectAll()
        #expect(model.selectedBytes == 5)
        model.scope = nil
        #expect(model.groups.count == 2)
        #expect(model.selectedBytes == 5, "what was chosen inside the folder stays chosen")
    }
}

@Suite struct GroupAppTests {
    private func group(_ yaml: String) throws -> FindingGroup {
        let file = URL(fileURLWithPath: "/r/x/rule.yaml")
        let rule = try RuleDecoding.decode(yaml: yaml, file: file)
        let loaded = LoadedRule(rule: rule, source: .pack("rules"), file: file, fixtures: [], yaml: "")
        let finding = Finding(
            ruleID: rule.id, source: "rules", path: "/Users/me/Library/Caches/x", bytes: 10, safety: .safe, keptReason: nil)
        return try #require(Groups.make(findings: [finding], rules: [loaded]).first)
    }

    @Test func aGroupKnowsTheAppsItsRuleIsAbout() throws {
        let slack = try group(
            """
            id: communication.slack-cache
            name: Slack caches
            version: 1
            category: communication
            description: Slack's caches.
            safety: safe
            find:
              paths: ["~/Library/Caches/com.tinyspeck.slackmacgap"]
            keep-if:
              - app-running: com.tinyspeck.slackmacgap
            """)
        #expect(slack.appIDs == ["com.tinyspeck.slackmacgap"])
        let npm = try group(
            """
            id: developer.npm-cache
            name: npm cache
            version: 1
            category: developer
            description: npm's cache.
            safety: safe
            find:
              paths: ["~/.npm/_cacache"]
            """)
        #expect(npm.appIDs.isEmpty, "a tool with no app keeps its tile")
    }

    @Test func anAIToolThatIsADesktopAppIsKnownByItsApp() {
        #expect(AITool.appIDs("Ollama") == ["com.electron.ollama"])
        #expect(AITool.appIDs("LM Studio").contains("ai.elementlabs.lmstudio"))
        #expect(AITool.appIDs("Claude Code").isEmpty, "a command line tool has no app")
    }
}
