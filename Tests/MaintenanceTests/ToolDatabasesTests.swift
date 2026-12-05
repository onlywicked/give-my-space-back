import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct ToolDatabasesTests {
    /// A database with about 12 MB of free pages: rows written, then deleted.
    private func bloated(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sql = """
            CREATE TABLE logs(body BLOB);
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000) INSERT INTO logs SELECT randomblob(4000) FROM n;
            DELETE FROM logs;
            """
        #expect(ProcessRunner.run("/usr/bin/sqlite3", [url.path, sql])?.status == 0)
    }

    private func env(_ home: URL, running: Set<String> = []) -> MaintenanceEnvironment {
        var env = MaintenanceEnvironment(
            home: home, userDir: nil, uid: getuid(), trash: .folder(home.appendingPathComponent(".test-trash")), runningBundleIDs: { [] },
            memoryPressureNormal: { true }, exists: { _ in true }, unload: { _ in }, loginItems: { .items([]) },
            removeLoginItems: { _ in 0 }, spotlight: { .answers })
        env.runningCommands = { running }
        return env
    }

    private var task: MaintenanceTask? { MaintenanceTask.all.first { $0.id == "compact-ai-databases" } }

    @Test func compactsAToolsDatabaseWhenItIsClosed() throws {
        let home = try TempDir()
        let db = home.path(".codex/logs_2.sqlite")
        try bloated(db)
        let task = try #require(task)

        let check = MaintenanceChecks.check(task, env(home.url))
        #expect(check.canRun)
        #expect(check.label?.hasPrefix("Frees 12") == true, "\(String(describing: check.label))")

        let result = ToolDatabases.compact(taskID: task.id, env(home.url))
        #expect(result.succeeded)
        #expect(DatabaseTasks.reclaimable(db) == 0)
    }

    @Test func aRunningToolIsLeftAlone() throws {
        let home = try TempDir()
        let db = home.path(".codex/logs_2.sqlite")
        try bloated(db)
        let task = try #require(task)

        #expect(MaintenanceChecks.check(task, env(home.url, running: ["codex"])) == .skip("Quit Codex first"))
        _ = ToolDatabases.compact(taskID: task.id, env(home.url, running: ["codex"]))
        #expect((DatabaseTasks.reclaimable(db) ?? 0) > 10_000_000, "never touched while Codex runs")
    }

    @Test func smallGainsAreNotWorthIt() throws {
        let home = try TempDir()
        let db = home.path(".local/share/opencode/opencode.db")
        try FileManager.default.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(ProcessRunner.run("/usr/bin/sqlite3", [db.path, "CREATE TABLE t(x);"])?.status == 0)
        let task = try #require(task)
        #expect(MaintenanceChecks.check(task, env(home.url)) == .skip("Not needed now"))
        let empty = try TempDir()
        #expect(MaintenanceChecks.check(task, env(empty.url)) == .skip("None found"))
    }
}
