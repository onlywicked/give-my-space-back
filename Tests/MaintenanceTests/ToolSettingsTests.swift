import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite(.serialized) struct ToolSettingsTests {
    private func home() throws -> TempDir {
        let home = try TempDir()
        try home.mkdir("project")
        try home.write("bin/real-server")
        try home.write(
            ".claude/settings.json",
            """
            {
              "theme": "dark",
              "hooks": {
                "SessionStart": [
                  { "hooks": [ { "type": "command", "command": "bash '/nowhere/hooks/state.sh' session" } ] },
                  { "hooks": [ { "type": "command", "command": "/bin/sh -c 'rex start || true'" } ] }
                ]
              }
            }
            """)
        try home.write(
            ".claude.json",
            """
            {
              "mcpServers": {
                "gone": { "command": "/nowhere/bin/gone-mcp" },
                "rea": { "command": "npx", "args": ["-y", "rea"] }
              },
              "projects": {
                "\(home.path("project").path)": { "mcpServers": { "local": { "command": "\(home.path("bin/real-server").path)" } } },
                "/nowhere/old-project": { "mcpServers": {} }
              }
            }
            """)
        try home.write(
            ".codex/config.toml",
            """
            model = "gpt"

            [mcp_servers.gone]
            command = "/nowhere/codex-mcp"
            args = ["serve"]

            [mcp_servers.gone.env]
            TOKEN = "x"

            [mcp_servers.ok]
            command = "npx"

            [memories]
            enabled = true
            """)
        try home.write(".cursor/mcp.json", #"{ "mcpServers": { "script": { "command": "node", "args": ["/nowhere/server.js"] } } }"#)
        return home
    }

    private func env(_ home: URL, running: Set<String> = []) -> MaintenanceEnvironment {
        var env = MaintenanceEnvironment(
            home: home, userDir: nil, uid: getuid(), trash: .folder(home.appendingPathComponent(".test-trash")), runningBundleIDs: { [] },
            memoryPressureNormal: { true }, exists: { _ in true }, unload: { _ in }, loginItems: { .items([]) },
            removeLoginItems: { _ in 0 }, spotlight: { .answers })
        env.runningCommands = { running }
        return env
    }

    @Test func findsEntriesWhoseProgramIsGone() throws {
        let home = try home()
        let found = ToolSettings.orphans(home: home.url)
        #expect(
            Set(found.map(\.label)) == [
                "Claude Code hook: /nowhere/hooks/state.sh", "Claude Code MCP server gone", "Claude Code settings for /nowhere/old-project",
                "Codex MCP server gone", "Cursor MCP server script",
            ])
        #expect(!found.contains { $0.label.contains("rea") || $0.label.contains("rex") || $0.label.contains("local") })
    }

    @Test func removesThemBehindABackupAndLeavesEverythingElse() throws {
        let home = try home()
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-orphaned-tool-settings" })
        #expect(MaintenanceChecks.check(task, env(home.url)) == .found("5 found"))

        let result = ToolSettings.remove(taskID: task.id, env(home.url))

        #expect(result.succeeded, "\(String(describing: result.message))")
        #expect(ToolSettings.orphans(home: home.url).isEmpty)
        let settings = try String(contentsOf: home.path(".claude/settings.json"), encoding: .utf8)
        #expect(settings.contains("rex start") && settings.contains("\"theme\": \"dark\""))
        let toml = try String(contentsOf: home.path(".codex/config.toml"), encoding: .utf8)
        #expect(
            toml == "model = \"gpt\"\n\n[mcp_servers.ok]\ncommand = \"npx\"\n\n[memories]\nenabled = true",
            "only the gone server's tables went")
        let backups = try FileManager.default.contentsOfDirectory(atPath: home.path(".test-trash").path)
        #expect(backups.count == 4, "one copy of each changed file: \(backups)")
    }

    @Test func theCheckCountsOnlyWhatCanBeRemovedNow() throws {
        let home = try TempDir()
        try home.write(".claude.json", #"{ "projects": { "/nowhere/old-project": {} } }"#)
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-orphaned-tool-settings" })
        #expect(MaintenanceChecks.check(task, env(home.url, running: ["claude"])) == .skip("Quit Claude Code first"))
        #expect(MaintenanceChecks.check(task, env(home.url)) == .found("1 found"))
    }

    @Test func claudeCodesOwnFileWaitsUntilItIsClosed() throws {
        let home = try home()
        let before = try String(contentsOf: home.path(".claude.json"), encoding: .utf8)
        let result = ToolSettings.remove(taskID: "remove-orphaned-tool-settings", env(home.url, running: ["claude"]))
        #expect(try String(contentsOf: home.path(".claude.json"), encoding: .utf8) == before, "Claude Code rewrites it while it runs")
        #expect(result.message?.contains("Quit Claude Code") == true, "\(String(describing: result.message))")
    }
}
