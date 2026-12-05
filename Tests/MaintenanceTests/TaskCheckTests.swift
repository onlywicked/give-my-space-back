import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct TaskCheckTests {
    /// Seconds between 1970 and 2001: Notification Center stores dates from 2001.
    static let appleEpoch: Double = 978_307_200

    private func environment(_ home: URL, running: Set<String> = [], pressureNormal: Bool = true) -> MaintenanceEnvironment {
        let trash = home.appendingPathComponent(".test-trash", isDirectory: true)
        return MaintenanceEnvironment(
            home: home, userDir: nil, uid: getuid(), trash: .folder(trash), runningBundleIDs: { running },
            memoryPressureNormal: { pressureNormal }, exists: { FileManager.default.isExecutableFile(atPath: $0) }, unload: { _ in },
            loginItems: { .items([]) }, removeLoginItems: { _ in 0 }, spotlight: { .answers })
    }

    private func sqlite(_ db: URL, _ sql: String) throws -> String {
        try FileManager.default.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        let result = try #require(ProcessRunner.run("/usr/bin/sqlite3", [db.path, sql]))
        #expect(result.status == 0, "\(sql)")
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func task(_ id: String) throws -> MaintenanceTask { try #require(MaintenanceTask.all.first { $0.id == id }) }

    @Test func oldNotificationsAreJudgedOnApplesClock() throws {
        let dir = try TempDir()
        let home = dir.url
        let db = home.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
        let now = Date().timeIntervalSince1970 - Self.appleEpoch
        _ = try sqlite(db, "CREATE TABLE record (rec_id INTEGER PRIMARY KEY, delivered_date REAL);")
        _ = try sqlite(db, "INSERT INTO record (delivered_date) VALUES (\(now - 40 * 86_400)), (\(now - 86_400));")
        let env = environment(home)

        #expect(MaintenanceChecks.check(try task("prune-notifications"), env) == .ready(note: "1 found"))
        let result = MaintenanceRunner.runUserTasks([try task("prune-notifications")], environment: env, lock: OperationLock(home: home))
        #expect(result.first?.succeeded == true)
        #expect(try sqlite(db, "SELECT COUNT(*) FROM record;") == "1", "the notification from yesterday stays")
    }

    @Test func downloadHistoryIsCountedAndCleared() throws {
        let dir = try TempDir()
        let home = dir.url
        let db = home.appendingPathComponent("Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2")
        _ = try sqlite(
            db, "CREATE TABLE LSQuarantineEvent (LSQuarantineEventIdentifier TEXT); INSERT INTO LSQuarantineEvent VALUES ('a'), ('b');")
        let env = environment(home)

        #expect(MaintenanceChecks.check(try task("clear-download-history"), env) == .ready(note: "2 entries"))
        _ = MaintenanceRunner.runUserTasks([try task("clear-download-history")], environment: env, lock: OperationLock(home: home))
        #expect(try sqlite(db, "SELECT COUNT(*) FROM LSQuarantineEvent;") == "0")
        #expect(MaintenanceChecks.check(try task("clear-download-history"), env) == .skip("None found"))
    }

    @Test func compactingWaitsForMailAndMessagesToQuit() throws {
        let dir = try TempDir()
        let home = dir.url
        let db = home.appendingPathComponent("Library/Messages/chat.db")
        _ = try sqlite(db, "PRAGMA page_size=4096; CREATE TABLE message (body BLOB);")
        _ = try sqlite(
            db,
            "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i < 600) INSERT INTO message SELECT randomblob(4000) FROM n;"
        )
        _ = try sqlite(db, "DELETE FROM message;")
        let task = try task("compact-mail-messages")

        #expect(MaintenanceChecks.check(task, environment(home, running: ["com.apple.MobileSMS"])) == .skip("Quit Mail and Messages first"))
        guard case .ready(let note) = MaintenanceChecks.check(task, environment(home)) else {
            Issue.record("expected a runnable check")
            return
        }
        #expect(note?.hasPrefix("Frees ") == true)
        _ = MaintenanceRunner.runUserTasks([task], environment: environment(home), lock: OperationLock(home: home))
        #expect(try sqlite(db, "PRAGMA freelist_count;") == "0")
    }

    @Test func brokenBackgroundServicesAreOnlyThoseWhoseProgramIsGone() throws {
        let dir = try TempDir()
        let home = dir.url
        let agents = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        func agent(_ name: String, _ plist: [String: Any]) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agents.appendingPathComponent("\(name).plist"))
        }
        try agent("gone", ["Label": "gone", "Program": "/Applications/Gone.app/Contents/MacOS/gone"])
        try agent("gone-args", ["Label": "gone-args", "ProgramArguments": ["/opt/gone/bin/helper", "--run"]])
        try agent("alive", ["Label": "alive", "ProgramArguments": ["/bin/sh", "-c", "true"]])
        try agent("unmounted", ["Label": "unmounted", "Program": "/Volumes/Not Connected Disk/tool"])
        try agent("relative", ["Label": "relative", "Program": "helper"])
        let env = environment(home)

        #expect(MaintenanceChecks.check(try task("remove-broken-launch-agents"), env) == .found("2 found"))
        let result = MaintenanceRunner.runUserTasks(
            [try task("remove-broken-launch-agents")], environment: env, lock: OperationLock(home: home))
        #expect(result.first?.succeeded == true)
        let left = try FileManager.default.contentsOfDirectory(atPath: agents.path).sorted()
        #expect(left == ["alive.plist", "relative.plist", "unmounted.plist"])
    }

    @Test func corruptPreferencesSkipTheOnesMacOSNeeds() throws {
        let dir = try TempDir()
        let home = dir.url
        let prefs = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        try FileManager.default.createDirectory(at: prefs, withIntermediateDirectories: true)
        let good = try PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .binary, options: 0)
        try good.write(to: prefs.appendingPathComponent("com.example.good.plist"))
        try Data("not a plist".utf8).write(to: prefs.appendingPathComponent("com.example.broken.plist"))
        try Data("not a plist".utf8).write(to: prefs.appendingPathComponent(".GlobalPreferences.plist"))
        try Data("not a plist".utf8).write(to: prefs.appendingPathComponent("loginwindow.plist"))
        try Data().write(to: prefs.appendingPathComponent("com.example.empty.plist"))
        let env = environment(home)

        #expect(MaintenanceChecks.check(try task("repair-preferences"), env) == .found("1 found"))
        _ = MaintenanceRunner.runUserTasks([try task("repair-preferences")], environment: env, lock: OperationLock(home: home))
        #expect(!FileManager.default.fileExists(atPath: prefs.appendingPathComponent("com.example.broken.plist").path))
        #expect(FileManager.default.fileExists(atPath: prefs.appendingPathComponent(".GlobalPreferences.plist").path))
        #expect(FileManager.default.fileExists(atPath: prefs.appendingPathComponent("loginwindow.plist").path))
        #expect(MaintenanceChecks.check(try task("repair-preferences"), env) == .skip("None found"))
    }

    @Test func memoryIsFreedOnlyUnderPressure() throws {
        let dir = try TempDir()
        let home = dir.url
        #expect(MaintenanceChecks.check(try task("purge-memory"), environment(home)) == .skip("Not needed now"))
        #expect(MaintenanceChecks.check(try task("purge-memory"), environment(home, pressureNormal: false)).canRun)
    }

    @Test func aMissingToolSaysSo() throws {
        let dir = try TempDir()
        var env = environment(dir.url)
        env.exists = { _ in false }
        #expect(MaintenanceChecks.check(try task("periodic-maintenance"), env) == .skip("Not available on this Mac"))
    }

    @Test func brokenLoginItemsAreOnlyThoseWhoseAppIsGone() throws {
        let dir = try TempDir()
        var env = environment(dir.url)
        let removed = LockedPaths()
        env.loginItems = {
            .items([
                LoginItem(name: "Gone", path: "/Applications/Gone Forever.app"),
                LoginItem(name: "Finder", path: "/System/Library/CoreServices/Finder.app"),
                LoginItem(name: "Disk", path: "/Volumes/Not Connected Disk/Tool.app"),
                LoginItem(name: "No path", path: ""),
            ])
        }
        env.removeLoginItems = { paths in
            removed.set(paths)
            return paths.count
        }
        let task = try task("remove-broken-login-items")

        #expect(MaintenanceChecks.check(task, env) == .found("1 found"))
        let result = MaintenanceRunner.runUserTasks([task], environment: env, lock: OperationLock(home: dir.url))
        #expect(result.first?.succeeded == true)
        #expect(removed.get() == ["/Applications/Gone Forever.app"])
    }

    @Test func loginItemsSayWhyTheyCannotBeChecked() throws {
        let dir = try TempDir()
        var env = environment(dir.url)
        let task = try task("remove-broken-login-items")
        env.loginItems = { .notAsked }
        #expect(MaintenanceChecks.check(task, env) == .ready(note: "Checks when you run it"))
        env.loginItems = { .notAllowed }
        #expect(MaintenanceChecks.check(task, env) == .skip("Allow control of System Events first"))
        env.loginItems = { .unreadable }
        #expect(MaintenanceChecks.check(task, env) == .skip("Could not read login items"))
        env.loginItems = { .items([LoginItem(name: "Disk", path: "/Volumes/Not Connected Disk/Tool.app")]) }
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
    }

    @Test func spotlightRestartsOnlyWhenItStopsAnswering() throws {
        let dir = try TempDir()
        var env = environment(dir.url)
        let task = try task("restart-spotlight")
        #expect(task.needsAdmin)
        env.spotlight = { .answers }
        #expect(MaintenanceChecks.check(task, env) == .skip("Not needed now"))
        env.spotlight = { .indexingOff }
        #expect(MaintenanceChecks.check(task, env) == .skip("Spotlight indexing is off"))
        env.spotlight = { .stuck }
        #expect(MaintenanceChecks.check(task, env) == .found("Not answering"))
    }
}

/// Collects what a closure under test was given.
final class LockedPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    func set(_ new: [String]) { lock.withLock { paths = new } }
    func get() -> [String] { lock.withLock { paths } }
}
