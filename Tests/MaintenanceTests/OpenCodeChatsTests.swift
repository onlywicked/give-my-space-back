import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct OpenCodeChatsTests {
    private let day: Double = 86_400_000

    /// Four chats: two old ones (one with a recent sub-chat), one recent, and an old sub-chat of the recent one.
    private func home() throws -> TempDir {
        let home = try TempDir()
        let db = home.path(".local/share/opencode/opencode.db")
        try FileManager.default.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970 * 1_000
        let old = Int(now - 200 * day)
        let recent = Int(now - 2 * day)
        let sql = """
            CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, title TEXT, time_updated INTEGER);
            CREATE TABLE message (id TEXT, session_id TEXT);
            INSERT INTO session VALUES ('old', NULL, 'Old chat', \(old));
            INSERT INTO session VALUES ('old-busy', NULL, 'Old with recent sub-chat', \(old));
            INSERT INTO session VALUES ('sub', 'old-busy', 'Sub-chat', \(recent));
            INSERT INTO session VALUES ('new', NULL, 'New chat', \(recent));
            INSERT INTO message VALUES ('m1', 'old');
            """
        #expect(ProcessRunner.run("/usr/bin/sqlite3", [db.path, sql])?.status == 0)
        return home
    }

    private func env(_ home: URL, running: Set<String> = [], deleted: LockedArray<String?>? = nil) -> MaintenanceEnvironment {
        var env = MaintenanceEnvironment(
            home: home, userDir: nil, uid: getuid(), trash: .folder(home.appendingPathComponent(".test-trash")), runningBundleIDs: { [] },
            memoryPressureNormal: { true }, exists: { _ in true }, unload: { _ in }, loginItems: { .items([]) },
            removeLoginItems: { _ in 0 }, spotlight: { .answers })
        env.runningCommands = { running }
        let db = home.appendingPathComponent(".local/share/opencode/opencode.db").path
        env.deleteOpenCodeChat = { id in
            deleted?.set(0, id)
            return ProcessRunner.run(
                "/usr/bin/sqlite3", [db, "DELETE FROM message WHERE session_id = '\(id)'; DELETE FROM session WHERE id = '\(id)';"])?.status
                == 0
        }
        return env
    }

    @Test func onlyOldChatsWithNothingRecentUnderThemAreFound() throws {
        let home = try home()
        #expect(OpenCodeChats.old(home: home.url)?.map(\.id) == ["old"])
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-old-opencode-chats" })
        #expect(MaintenanceChecks.check(task, env(home.url)) == .ready(note: "1 found"), "listed, never recommended")
        #expect(MaintenanceChecks.check(task, env(home.url, running: ["opencode"])) == .skip("Quit OpenCode first"))
    }

    @Test func removesThemWithOpenCodeAfterCopyingTheDatabaseToTheTrash() throws {
        let home = try home()
        let deleted = LockedArray<String?>([nil])
        let result = OpenCodeChats.remove(taskID: "remove-old-opencode-chats", env(home.url, deleted: deleted))

        #expect(result.succeeded, "\(String(describing: result.message))")
        #expect(deleted.values == ["old"])
        #expect(OpenCodeChats.old(home: home.url)?.isEmpty == true)
        let trash = FileManager.default.subpaths(atPath: home.path(".test-trash").path) ?? []
        #expect(trash.contains { $0.hasSuffix("OpenCode chats before cleanup/opencode.db") }, "\(trash)")
    }

    @Test func aChatThatIsStillThereAfterwardsIsReported() throws {
        let home = try home()
        var env = env(home.url)
        env.deleteOpenCodeChat = { _ in true }
        let result = OpenCodeChats.remove(taskID: "remove-old-opencode-chats", env)
        #expect(!result.succeeded)
        #expect(result.message == "OpenCode did not remove 1 chat")
    }

    @Test func testsNeverReachTheRealOpenCode() {
        let env = env(URL(fileURLWithPath: "/nowhere"))
        var plain = env
        plain = MaintenanceEnvironment(
            home: env.home, userDir: nil, uid: env.uid, trash: env.trash, runningBundleIDs: { [] }, memoryPressureNormal: { true },
            exists: { _ in true }, unload: { _ in }, loginItems: { .items([]) }, removeLoginItems: { _ in 0 }, spotlight: { .answers })
        #expect(!plain.deleteOpenCodeChat("x"))
    }
}
