import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct AIToolDataTests {
    private let known = [
        AIToolData(name: "Gemini CLI", packages: ["npm:@google/gemini-cli"], data: ["~/.gemini"], sharedWith: []),
        AIToolData(name: "Codex", packages: ["npm:@openai/codex"], data: ["~/.codex"], sharedWith: ["com.openai.codex"]),
        AIToolData(name: "Claude Code", packages: ["npm:@anthropic-ai/claude-code"], data: ["~/.claude"], sharedWith: []),
    ]

    private func tools(_ root: TempDir) -> CommandLineTools {
        CommandLineTools(
            home: root.path("home"), lock: OperationLock(url: root.path("op.lock")), locate: { "/b/\($0)" },
            run: { command in command.contains("uninstall") ? (0, "") : nil }, trash: .folder(root.path("Trash")), aiTools: known,
            appName: { $0 == "com.openai.codex" ? "ChatGPT" : nil })
    }

    private func npm(_ name: String) -> CommandLineTool {
        CommandLineTool(name: name, manager: .npm, version: "1.0", summary: nil, bytes: 10, folder: nil)
    }

    @Test func anAIToolsChatsAndSettingsGoWithItUnlessAnAppSharesThem() throws {
        let root = try TempDir()
        try root.write("home/.gemini/settings.json", "{}")
        try root.write("home/.codex/config.toml", "x")
        let tools = tools(root)

        #expect(tools.aiData(of: npm("@google/gemini-cli")) == AIToolData.Removal(folders: [root.path("home/.gemini")], keptBecause: nil))
        #expect(tools.aiData(of: npm("@openai/codex")).keptBecause == "ChatGPT uses them too")
        #expect(tools.aiData(of: npm("left-pad")) == AIToolData.Removal(folders: [], keptBecause: nil))

        let failures = tools.uninstall([npm("@google/gemini-cli"), npm("@openai/codex")])

        #expect(failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.path("home/.gemini").path))
        let trashed = (try? FileManager.default.contentsOfDirectory(atPath: root.path("Trash").path)) ?? []
        #expect(trashed.count == 1, "to the Trash, so it can be put back")
        #expect(FileManager.default.fileExists(atPath: root.path("home/.codex/config.toml").path))
    }

    @Test func dataHoldingSomethingTheAppProtectsStays() throws {
        let root = try TempDir()
        try root.write("home/.claude/settings.json", "{}")
        try root.write("home/.claude/plans/plan.md", "my plan")
        let removal = tools(root).aiData(of: npm("@anthropic-ai/claude-code"))
        #expect(removal.folders.isEmpty)
        #expect(removal.keptBecause == "they hold your plans, skills or other work")
    }
}
