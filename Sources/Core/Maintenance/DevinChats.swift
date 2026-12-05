import Foundation
import Platform

/// Devin's command line tool keeps every chat in one SQLite database, with the chat's rows in each table that has a
/// `session_id`. Old chats are removed in one transaction, after a copy of the database goes to the Trash, while Devin
/// is closed. A chat a recent one was forked from stays.
enum DevinChats {
    static let age: TimeInterval = 90 * 86_400
    /// The ids Devin makes; anything else is left alone, so no id is ever read as SQL.
    static let idPattern = "^[a-zA-Z0-9][a-zA-Z0-9_-]{0,159}$"

    static func database(home: URL) -> URL { home.appendingPathComponent(".local/share/devin/cli/sessions.db") }

    /// Chats with no activity for 3 months. Nil when there is no readable database.
    static func old(home: URL, now: Date = Date()) -> [String]? {
        let db = database(home: home)
        guard FileManager.default.fileExists(atPath: db.path),
            let output = DatabaseTasks.sqlite(
                db, "SELECT id, last_activity_at, COALESCE(fork_session_id,'') FROM sessions;", readOnly: true)
        else { return nil }
        let rows = output.split(whereSeparator: \.isNewline).map {
            $0.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        }
        let cutoff = now.addingTimeInterval(-age)
        let recentBases = Set(rows.filter { ($0.count > 2) && (date($0[1]).map { $0 >= cutoff } ?? true) }.map { $0[2] })
        return rows.compactMap { row in
            guard row.count > 2, let when = date(row[1]), when < cutoff, !recentBases.contains(row[0]),
                row[0].range(of: idPattern, options: .regularExpression) != nil
            else { return nil }
            return row[0]
        }
    }

    /// Milliseconds or seconds since 1970, or an ISO 8601 date.
    static func date(_ text: String) -> Date? {
        if let number = Double(text) { return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1_000 : number) }
        return ISO8601DateFormatter().date(from: text)
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let chats = old(home: env.home), !chats.isEmpty else { return .skip("None found") }
        if env.runningCommands().contains("devin") { return .skip("Quit Devin first") }
        // Never recommended: removing chats is the person's choice, made under All tasks.
        return .ready(note: "\(chats.count) found")
    }

    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard !env.runningCommands().contains("devin") else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Quit Devin first")
        }
        let db = database(home: env.home)
        guard let chats = old(home: env.home), !chats.isEmpty else {
            return MaintenanceResult(taskID: taskID, succeeded: true, message: "None found")
        }
        guard DatabaseCopy.toTrash(db, named: "Devin chats before cleanup", env) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not copy the database to the Trash")
        }
        let tablesSQL =
            "SELECT m.name FROM sqlite_schema m WHERE m.type='table' AND EXISTS (SELECT 1 FROM pragma_table_info(m.name) WHERE name='session_id');"
        let tables = (DatabaseTasks.sqlite(db, tablesSQL, readOnly: true) ?? "").split(whereSeparator: \.isNewline).map(String.init)
            .filter { $0.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil }
        let ids = chats.map { "'\($0)'" }.joined(separator: ",")
        let script =
            (["PRAGMA foreign_keys=ON;", "BEGIN IMMEDIATE;"]
            + tables.map { "DELETE FROM \"\($0)\" WHERE session_id IN (\(ids));" }
            + ["DELETE FROM sessions WHERE id IN (\(ids));", "COMMIT;"]).joined(separator: "\n")
        let ran = ProcessRunner.run("/usr/bin/sqlite3", ["-batch", "-bail", "-cmd", ".timeout 5000", db.path, script])
        let left = Set(old(home: env.home) ?? []).intersection(chats).count
        guard ran?.status == 0, left == 0 else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not remove the chats; the copy is in the Trash")
        }
        return MaintenanceResult(taskID: taskID, succeeded: true, message: "Removed \(chats.count) \(chats.count == 1 ? "chat" : "chats")")
    }
}
