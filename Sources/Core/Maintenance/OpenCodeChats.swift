import Foundation
import Platform

/// OpenCode keeps every chat in one SQLite database. Old chats are removed with OpenCode's own `session delete`, which
/// also removes their messages and parts, after a copy of the database goes to the Trash.
enum OpenCodeChats {
    struct Chat: Equatable {
        let id: String
    }

    static let age: TimeInterval = 90 * 86_400

    static func database(home: URL) -> URL { home.appendingPathComponent(".local/share/opencode/opencode.db") }

    /// Top-level chats not changed in 3 months, with no sub-chat changed since then. Nil when there is no readable database.
    static func old(home: URL, now: Date = Date()) -> [Chat]? {
        let db = database(home: home)
        guard FileManager.default.fileExists(atPath: db.path) else { return nil }
        let cutoff = Int((now.timeIntervalSince1970 - age) * 1_000)
        let sql = """
            SELECT s.id FROM session s WHERE s.parent_id IS NULL AND s.time_updated < \(cutoff)
            AND NOT EXISTS (SELECT 1 FROM session c WHERE c.parent_id = s.id AND c.time_updated >= \(cutoff)) ORDER BY s.time_updated;
            """
        guard let output = DatabaseTasks.sqlite(db, sql) else { return nil }
        return output.split(whereSeparator: \.isNewline).map { Chat(id: String($0)) }
    }

    static func command(home: URL) -> String? { CommandSearch(home: home).locate("opencode") }

    static func deleteLive(_ id: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let command = command(home: home) else { return false }
        return ProcessRunner.run(command, ["session", "delete", id], timeout: 60)?.status == 0
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let chats = old(home: env.home) else { return .skip("None found") }
        if chats.isEmpty { return .skip("None found") }
        if env.runningCommands().contains("opencode") { return .skip("Quit OpenCode first") }
        // Never recommended: removing chats is the person's choice, made under All tasks.
        return .ready(note: "\(chats.count) found")
    }

    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard !env.runningCommands().contains("opencode") else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Quit OpenCode first")
        }
        guard let chats = old(home: env.home), !chats.isEmpty else {
            return MaintenanceResult(taskID: taskID, succeeded: true, message: "None found")
        }
        guard DatabaseCopy.toTrash(database(home: env.home), named: "OpenCode chats before cleanup", env) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not copy the database to the Trash")
        }
        for chat in chats { _ = env.deleteOpenCodeChat(chat.id) }
        let left = Set((old(home: env.home) ?? []).map(\.id)).intersection(chats.map(\.id)).count
        guard left == 0 else {
            return MaintenanceResult(
                taskID: taskID, succeeded: false, message: "OpenCode did not remove \(left) \(left == 1 ? "chat" : "chats")")
        }
        let count = chats.count
        return MaintenanceResult(taskID: taskID, succeeded: true, message: "Removed \(count) \(count == 1 ? "chat" : "chats")")
    }
}

/// A database and its journal files, in one folder in the Trash, to put back if a chat is missed.
enum DatabaseCopy {
    static func toTrash(_ db: URL, named name: String, _ env: MaintenanceEnvironment) -> Bool {
        _ = DatabaseTasks.sqlite(db, "PRAGMA wal_checkpoint(TRUNCATE);")
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = staging.appendingPathComponent(name, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let file = URL(fileURLWithPath: db.path + suffix)
                if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
                }
            }
            _ = try env.trash.move(folder)
            return true
        } catch {
            return false
        }
    }
}
