import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct CodexChatsTests {
    /// Codex's layout: chats in `state_5.sqlite` with their rollout files, a spawn edge and a finished backfill.
    private func home(backfill: String = "complete") throws -> TempDir {
        let home = try TempDir()
        let codex = home.path(".codex")
        let now = Date().timeIntervalSince1970 * 1_000
        let old = Int(now - 200 * 86_400_000)
        let recent = Int(now - 2 * 86_400_000)
        try home.mkdir("code/live")
        var rows: [String] = []
        for (id, updated, pinned, cwd) in [
            ("aaaaaaaa-0000-0000-0000-000000000001", old, 0, home.path("code/live").path),
            ("aaaaaaaa-0000-0000-0000-000000000002", old, 1, home.path("code/live").path),
            ("aaaaaaaa-0000-0000-0000-000000000003", old, 0, home.path("code/live").path),
            ("aaaaaaaa-0000-0000-0000-000000000004", recent, 0, home.path("code/live").path),
            ("aaaaaaaa-0000-0000-0000-000000000005", recent, 0, home.path("code/gone").path),
            ("aaaaaaaa-0000-0000-0000-000000000006", recent, 0, "/Volumes/Work/project"),
        ] {
            let rollout = home.path(".codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-\(id).jsonl")
            try home.write(".codex/sessions/2026/01/01/\(rollout.lastPathComponent)", String(repeating: "x", count: 5_000))
            rows.append("INSERT INTO threads VALUES ('\(id)', '\(rollout.path)', \(updated), \(pinned), '\(cwd)', 'Chat');")
        }
        let sql = """
            CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, updated_at_ms INTEGER, is_pinned INTEGER, cwd TEXT,
              title TEXT);
            CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
            CREATE TABLE backfill_state (status TEXT);
            INSERT INTO backfill_state VALUES ('\(backfill)');
            INSERT INTO thread_spawn_edges VALUES ('aaaaaaaa-0000-0000-0000-000000000003', 'aaaaaaaa-0000-0000-0000-000000000004', 'done');
            \(rows.joined(separator: "\n"))
            """
        #expect(ProcessRunner.run("/usr/bin/sqlite3", [codex.appendingPathComponent("state_5.sqlite").path, sql])?.status == 0)
        return home
    }

    /// Codex's own delete, played by removing the row and the rollout, as `codex delete --force` does.
    private func env(_ home: URL, running: Set<String> = [], supported: CodexChats.DeleteSupport = .supported, deletes: Bool = true)
        -> MaintenanceEnvironment
    {
        var env = MaintenanceEnvironment(
            home: home, userDir: nil, uid: getuid(), trash: .folder(home.appendingPathComponent(".test-trash")), runningBundleIDs: { [] },
            memoryPressureNormal: { true }, exists: { _ in true }, unload: { _ in }, loginItems: { .items([]) },
            removeLoginItems: { _ in 0 }, spotlight: { .answers })
        env.runningCommands = { running }
        env.codexDeleteSupported = { supported }
        let db = home.appendingPathComponent(".codex/state_5.sqlite")
        env.deleteCodexChat = { id in
            guard deletes else { return true }
            if let path = DatabaseTasks.sqlite(db, "SELECT rollout_path FROM threads WHERE id = '\(id)';") {
                try? FileManager.default.removeItem(atPath: path)
            }
            return DatabaseTasks.sqlite(db, "DELETE FROM threads WHERE id = '\(id)';") != nil
        }
        return env
    }

    /// The one item the test Trash holds, which keeps each item in a folder of its own.
    private func copyInTrash(_ home: TempDir) -> URL? {
        let trash = home.path(".test-trash")
        guard let slot = try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil).first else { return nil }
        return try? FileManager.default.contentsOfDirectory(at: slot, includingPropertiesForKeys: nil).first
    }

    private func ids(_ home: TempDir) -> String? {
        DatabaseTasks.sqlite(home.path(".codex/state_5.sqlite"), "SELECT substr(id, 36) FROM threads ORDER BY id;")
    }

    @Test func oldChatsGoButPinnedOnesAndParentsOfChatsStillHereStay() throws {
        let home = try home()
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-old-codex-chats" })
        #expect(MaintenanceChecks.check(task, env(home.url)) == .ready(note: "1 found"))

        let result = CodexChats.remove(.old, taskID: task.id, env(home.url))

        #expect(result == MaintenanceResult(taskID: task.id, succeeded: true, message: "Removed 1 chat"))
        #expect(ids(home) == "2\n3\n4\n5\n6")
        let copy = try #require(copyInTrash(home))
        #expect(copy.lastPathComponent == "Codex chats before cleanup")
        let kept = try FileManager.default.contentsOfDirectory(atPath: copy.path).sorted()
        #expect(kept == ["rollout-2026-01-01T00-00-00-aaaaaaaa-0000-0000-0000-000000000001.jsonl", "state_5.sqlite"])
    }

    @Test func chatsWhoseProjectFolderIsGoneGoButNeverOnesOnAnotherDisk() throws {
        let home = try home()
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-codex-chats-without-project" })
        #expect(MaintenanceChecks.check(task, env(home.url)) == .ready(note: "1 found"))

        let result = CodexChats.remove(.projectGone, taskID: task.id, env(home.url))

        #expect(result.succeeded)
        #expect(ids(home) == "1\n2\n3\n4\n6", "a project on a disk that is not connected may come back")
    }

    @Test func nothingIsRemovedWhileCodexRunsOrCannotDeleteOrHasNotIndexedEverything() throws {
        let home = try home()
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-old-codex-chats" })
        #expect(MaintenanceChecks.check(task, env(home.url, running: ["codex"])) == .skip("Quit Codex first"))
        #expect(MaintenanceChecks.check(task, env(home.url, supported: .needsUpdate)) == .skip("Update Codex to remove chats"))
        #expect(MaintenanceChecks.check(task, env(home.url, supported: .notInstalled)) == .skip("Codex is not installed"))
        let indexing = try self.home(backfill: "running")
        #expect(MaintenanceChecks.check(task, env(indexing.url)) == .skip("Codex is still indexing its chats"))
        #expect(CodexChats.remove(.old, taskID: task.id, env(home.url, running: ["codex"])).succeeded == false)
        #expect(ids(home) == "1\n2\n3\n4\n5\n6")
    }

    @Test func aDeleteThatDidNotFinishIsReportedAndTheCopyStays() throws {
        let home = try home()
        let result = CodexChats.remove(.old, taskID: "remove-old-codex-chats", env(home.url, deletes: false))
        #expect(result == MaintenanceResult(taskID: "remove-old-codex-chats", succeeded: false, message: "Codex did not remove 1 chat"))
        #expect(copyInTrash(home)?.lastPathComponent == "Codex chats before cleanup")
    }

    @Test func theNewestStateDatabaseIsTheOneCodexUses() throws {
        let home = try TempDir()
        for name in ["state_4.sqlite", "state_12.sqlite", "state_5.sqlite-wal", "logs_2.sqlite"] { try home.write(".codex/\(name)") }
        #expect(CodexChats.database(home: home.url)?.lastPathComponent == "state_12.sqlite")
        #expect(CodexChats.supportsDelete(help: "Permanently delete a saved session\n\nUsage: codex delete [OPTIONS] <SESSION>") == true)
        #expect(CodexChats.supportsDelete(help: "error: unrecognized subcommand 'delete'") == false)
    }
}
