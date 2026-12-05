import Foundation
import Platform

/// Codex keeps each chat as a rollout file and a row in its newest `state_N.sqlite`. Chats go with Codex's own
/// `codex delete --force`, after a copy of their rollout files and of the database goes to the Trash, and are checked
/// gone after. Pinned chats stay, and so does a chat whose spawned chats are still here.
public enum CodexChats {
    /// Which chats a task removes.
    public enum Pick: Equatable, Sendable {
        /// Not updated in 3 months.
        case old
        /// The folder the chat worked in is gone, on this Mac's own disk.
        case projectGone
    }

    /// Whether the installed Codex can delete a chat.
    public enum DeleteSupport: Equatable, Sendable {
        case supported, needsUpdate, notInstalled
    }

    struct Chat: Equatable {
        let id: String
        let rollout: String
    }

    static let age: TimeInterval = 90 * 86_400

    static func folder(home: URL) -> URL { home.appendingPathComponent(".codex", isDirectory: true) }

    /// The `state_N.sqlite` with the highest N: Codex moves to a new one when its layout changes.
    static func database(home: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(home: home).path)) ?? []
        let newest = names.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"),
                let number = Int(name.dropFirst("state_".count).dropLast(".sqlite".count))
            else { return nil }
            return (number, name)
        }.max { $0.0 < $1.0 }
        return newest.map { folder(home: home).appendingPathComponent($0.1) }
    }

    enum Listing: Equatable {
        case chats([Chat])
        case indexing
        case unreadable
    }

    static func chats(_ pick: Pick, home: URL, now: Date = Date()) -> Listing {
        guard let db = database(home: home) else { return .unreadable }
        // While Codex is still moving old chats into the database, it does not list every chat yet.
        if DatabaseTasks.sqlite(db, "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'backfill_state';") == "backfill_state"
        {
            guard let status = DatabaseTasks.sqlite(db, "SELECT status FROM backfill_state;") else { return .unreadable }
            guard status.split(whereSeparator: \.isNewline).allSatisfy({ $0 == "complete" }) else { return .indexing }
        }
        // Tabs between the columns: sqlite3 prints control characters escaped, but a tab as it is.
        let tab = " || char(9) || "
        let columns = ["id", "rollout_path", "updated_at_ms", "is_pinned", "cwd"].joined(separator: tab)
        guard let rows = DatabaseTasks.sqlite(db, "SELECT \(columns) FROM threads;", readOnly: true) else { return .unreadable }
        let edges = DatabaseTasks.sqlite(db, "SELECT parent_thread_id || ' ' || child_thread_id FROM thread_spawn_edges;") ?? ""
        let all = rows.split(whereSeparator: \.isNewline).map { $0.components(separatedBy: "\t") }.filter { $0.count == 5 }
        let ids = Set(all.map { $0[0] })
        // A chat whose spawned chats are still here stays with them.
        let parents = Set(
            edges.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                let parts = line.split(separator: " ").map(String.init)
                return parts.count == 2 && ids.contains(parts[1]) ? parts[0] : nil
            })
        let cutoff = (now.timeIntervalSince1970 - age) * 1_000
        return .chats(
            all.compactMap { row in
                guard row[3] == "0", !parents.contains(row[0]) else { return nil }
                switch pick {
                case .old: guard let updated = Double(row[2]), updated < cutoff else { return nil }
                case .projectGone: guard projectIsGone(row[4]) else { return nil }
                }
                return Chat(id: row[0], rollout: row[1])
            })
    }

    /// A project folder is gone when it was on this Mac's own disk and is no longer there. One on another disk may come
    /// back when that disk is connected.
    static func projectIsGone(_ cwd: String) -> Bool {
        guard cwd.hasPrefix("/"), !cwd.hasPrefix("/Volumes/") else { return false }
        return !FileManager.default.fileExists(atPath: cwd)
    }

    static func check(_ pick: Pick, _ env: MaintenanceEnvironment) -> TaskCheck {
        switch chats(pick, home: env.home, now: env.now()) {
        case .unreadable: return .skip("None found")
        case .indexing: return .skip("Codex is still indexing its chats")
        case .chats(let chats):
            if chats.isEmpty { return .skip("None found") }
            if let blocked = blocked(env) { return .skip(blocked) }
            // Never recommended: removing chats is the person's choice, made under All tasks.
            return .ready(note: "\(chats.count) found")
        }
    }

    private static func blocked(_ env: MaintenanceEnvironment) -> String? {
        if env.runningCommands().contains("codex") || env.runningBundleIDs().contains("com.openai.codex") { return "Quit Codex first" }
        switch env.codexDeleteSupported() {
        case .notInstalled: return "Codex is not installed"
        case .needsUpdate: return "Update Codex to remove chats"
        case .supported: return nil
        }
    }

    static func remove(_ pick: Pick, taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        if let blocked = blocked(env) { return MaintenanceResult(taskID: taskID, succeeded: false, message: blocked) }
        guard case .chats(let chats) = chats(pick, home: env.home, now: env.now()), !chats.isEmpty, let db = database(home: env.home)
        else { return MaintenanceResult(taskID: taskID, succeeded: true, message: "None found") }
        guard copyToTrash(chats, database: db, env) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not copy the chats to the Trash")
        }
        for chat in chats { _ = env.deleteCodexChat(chat.id) }
        let remaining = Set((DatabaseTasks.sqlite(db, "SELECT id FROM threads;") ?? "").split(whereSeparator: \.isNewline).map(String.init))
        let left = chats.filter { remaining.contains($0.id) || FileManager.default.fileExists(atPath: $0.rollout) }.count
        guard left == 0 else {
            return MaintenanceResult(
                taskID: taskID, succeeded: false, message: "Codex did not remove \(left) \(left == 1 ? "chat" : "chats")")
        }
        let count = chats.count
        return MaintenanceResult(taskID: taskID, succeeded: true, message: "Removed \(count) \(count == 1 ? "chat" : "chats")")
    }

    /// The chats' rollout files and the database, in one folder in the Trash: putting them back restores the chats.
    private static func copyToTrash(_ chats: [Chat], database db: URL, _ env: MaintenanceEnvironment) -> Bool {
        _ = DatabaseTasks.sqlite(db, "PRAGMA wal_checkpoint(TRUNCATE);")
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = staging.appendingPathComponent("Codex chats before cleanup", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var files = chats.map { URL(fileURLWithPath: $0.rollout) }
            files += ["", "-wal", "-shm"].map { URL(fileURLWithPath: db.path + $0) }
            for file in files where FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
            }
            _ = try env.trash.move(folder)
            return true
        } catch {
            return false
        }
    }

    /// Whether `codex delete --help` shows the command: older versions have no `delete`.
    static func supportsDelete(help: String) -> Bool { help.contains("Usage: codex delete") }

    /// Codex's own command: the standalone install, the one in the ChatGPT app, then the first on the search path.
    static func command(home: URL) -> String? {
        let bundled = [
            home.appendingPathComponent(".codex/packages/standalone/current/bin/codex").path,
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
        ]
        return bundled.first { FileManager.default.isExecutableFile(atPath: $0) } ?? CommandSearch(home: home).locate("codex")
    }

    static func supportsDeleteLive() -> DeleteSupport {
        guard let command = command(home: FileManager.default.homeDirectoryForCurrentUser) else { return .notInstalled }
        let help = ProcessRunner.run(command, ["delete", "--help"], timeout: 30)?.output ?? ""
        return supportsDelete(help: help) ? .supported : .needsUpdate
    }

    static func deleteLive(_ id: String) -> Bool {
        guard UUID(uuidString: id) != nil, let command = command(home: FileManager.default.homeDirectoryForCurrentUser) else {
            return false
        }
        return ProcessRunner.run(command, ["delete", "--force", id], timeout: 60)?.status == 0
    }
}
