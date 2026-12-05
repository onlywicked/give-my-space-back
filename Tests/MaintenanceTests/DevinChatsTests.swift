import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct DevinChatsTests {
    /// Three chats in Devin's layout: an old one with messages, an old one a recent chat was forked from, and a recent one.
    private func home() throws -> TempDir {
        let home = try TempDir()
        let db = home.path(".local/share/devin/cli/sessions.db")
        try FileManager.default.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970 * 1_000
        let old = Int(now - 200 * 86_400_000)
        let recent = Int(now - 2 * 86_400_000)
        let sql = """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, title TEXT, working_directory TEXT, last_activity_at INTEGER,
              workspace_dirs TEXT, fork_session_id TEXT);
            CREATE TABLE messages (id TEXT, session_id TEXT, body TEXT);
            CREATE TABLE settings (key TEXT, value TEXT);
            INSERT INTO sessions VALUES ('old', 'Old chat', '/u/code', \(old), '[]', NULL);
            INSERT INTO sessions VALUES ('forked-from', 'Base', '/u/code', \(old), '[]', NULL);
            INSERT INTO sessions VALUES ('new', 'New chat', '/u/code', \(recent), '[]', 'forked-from');
            INSERT INTO messages VALUES ('m1', 'old', 'hello');
            INSERT INTO messages VALUES ('m2', 'new', 'hi');
            INSERT INTO settings VALUES ('theme', 'dark');
            """
        #expect(ProcessRunner.run("/usr/bin/sqlite3", [db.path, sql])?.status == 0)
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

    @Test func oldChatsGoWithTheirMessagesAfterACopyAndAForkedFromChatStays() throws {
        let home = try home()
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-old-devin-chats" })
        #expect(MaintenanceChecks.check(task, env(home.url)) == .ready(note: "1 found"))
        #expect(MaintenanceChecks.check(task, env(home.url, running: ["devin"])) == .skip("Quit Devin first"))

        let result = DevinChats.remove(taskID: task.id, env(home.url))

        #expect(result == MaintenanceResult(taskID: task.id, succeeded: true, message: "Removed 1 chat"))
        let db = home.path(".local/share/devin/cli/sessions.db")
        #expect(DatabaseTasks.sqlite(db, "SELECT id FROM sessions ORDER BY id;") == "forked-from\nnew")
        #expect(DatabaseTasks.sqlite(db, "SELECT id FROM messages;") == "m2")
        #expect(DatabaseTasks.sqlite(db, "SELECT count(*) FROM settings;") == "1")
        let copies = (try? FileManager.default.contentsOfDirectory(atPath: home.path(".test-trash").path)) ?? []
        #expect(copies.count == 1, "a copy of the database first")
    }
}
