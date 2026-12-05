import Foundation
import Platform

/// Mail, Messages, Notification Center and download history: SQLite files changed through `/usr/bin/sqlite3`, which waits
/// for the app that owns them to finish writing instead of failing.
enum DatabaseTasks {
    static let mailID = "com.apple.mail"
    static let messagesID = "com.apple.MobileSMS"
    /// Notification Center dates count seconds from 2001; `strftime('%s')` counts from 1970.
    static let olderThan30Days = "delivered_date < strftime('%s','now','-30 days') - 978307200"

    static func sqlite(_ db: URL, _ sql: String, readOnly: Bool = false) -> String? {
        let arguments = ["-batch", "-noheader", "-cmd", ".timeout 5000"] + (readOnly ? ["-readonly"] : []) + [db.path, sql]
        guard let result = ProcessRunner.run("/usr/bin/sqlite3", arguments), result.status == 0 else { return nil }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func count(_ db: URL, _ sql: String) -> Int? { sqlite(db, sql, readOnly: true).flatMap { Int($0) } }

    // MARK: Mail and Messages

    /// Mail's envelope index in every `Mail/V*` folder, and Messages' chat database. nil when Mail's folder cannot be listed.
    static func mailAndMessages(_ env: MaintenanceEnvironment) -> [URL]? {
        let library = env.home.appendingPathComponent("Library", isDirectory: true)
        let mail = library.appendingPathComponent("Mail", isDirectory: true)
        var found: [URL] = []
        if FileManager.default.fileExists(atPath: mail.path) {
            guard let versions = try? FileManager.default.contentsOfDirectory(atPath: mail.path) else { return nil }
            for version in versions.sorted() where version.hasPrefix("V") {
                let index = mail.appendingPathComponent("\(version)/MailData/Envelope Index")
                if FileManager.default.fileExists(atPath: index.path) { found.append(index) }
            }
        }
        let chat = library.appendingPathComponent("Messages/chat.db")
        if FileManager.default.fileExists(atPath: chat.path) { found.append(chat) }
        return found
    }

    /// Bytes a database would give back: its free pages. nil when it cannot be read or fails its integrity check.
    static func reclaimable(_ db: URL) -> Int64? {
        guard sqlite(db, "PRAGMA integrity_check;", readOnly: true) == "ok",
            let pages = sqlite(db, "PRAGMA freelist_count; PRAGMA page_size;", readOnly: true)?.split(separator: "\n"),
            pages.count == 2, let free = Int64(pages[0]), let size = Int64(pages[1])
        else { return nil }
        return free * size
    }

    static func checkCompact(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let databases = mailAndMessages(env) else { return .skip("Allow Full Disk Access first") }
        if databases.isEmpty { return .skip("None found") }
        let sizes = databases.map(reclaimable)
        if sizes.allSatisfy({ $0 == nil }) { return .skip("Allow Full Disk Access first") }
        let total = sizes.compactMap(\.self).reduce(0, +)
        if total < 1_000_000 { return .skip("Not needed now") }
        if !env.runningBundleIDs().isDisjoint(with: [mailID, messagesID]) { return .skip("Quit Mail and Messages first") }
        return .ready(note: "Frees \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
    }

    static func compact(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        var freed: Int64 = 0
        var failed = 0
        for db in mailAndMessages(env) ?? [] {
            guard let before = reclaimable(db), before > 0 else { continue }
            if sqlite(db, "PRAGMA wal_checkpoint(TRUNCATE); VACUUM;") != nil, let after = reclaimable(db) {
                freed += before - after
            } else {
                failed += 1
            }
        }
        let summary = "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))"
        return MaintenanceResult(
            taskID: taskID, succeeded: failed == 0, message: failed == 0 ? summary : "\(summary); \(failed) could not be compacted")
    }

    // MARK: Notification Center

    static func notificationDatabase(_ env: MaintenanceEnvironment) -> URL? {
        let candidates = [
            env.home.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db"),
            env.userDir?.appendingPathComponent("com.apple.notificationcenter/db2/db"),
        ]
        return candidates.compactMap(\.self).first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func checkNotifications(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let db = notificationDatabase(env) else { return .skip("None found") }
        guard let old = count(db, "SELECT COUNT(*) FROM record WHERE \(olderThan30Days);") else {
            return .skip("Allow Full Disk Access first")
        }
        return old == 0 ? .skip("None found") : .ready(note: "\(old) found")
    }

    static func pruneNotifications(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard let db = notificationDatabase(env) else { return MaintenanceResult(taskID: taskID, succeeded: true, message: nil) }
        let before = count(db, "SELECT COUNT(*) FROM record WHERE \(olderThan30Days);") ?? 0
        // The VACUUM can find Notification Center busy; the records are gone once the DELETE has run, so only they decide.
        _ = sqlite(db, "DELETE FROM record WHERE \(olderThan30Days); VACUUM;")
        let left = count(db, "SELECT COUNT(*) FROM record WHERE \(olderThan30Days);")
        guard left == 0 else { return MaintenanceResult(taskID: taskID, succeeded: false, message: "Notification Center was busy") }
        return MaintenanceResult(taskID: taskID, succeeded: true, message: "Cleared \(before)")
    }

    // MARK: Download history

    static func downloadHistory(_ env: MaintenanceEnvironment) -> URL {
        env.home.appendingPathComponent("Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2")
    }

    static func checkDownloadHistory(_ env: MaintenanceEnvironment) -> TaskCheck {
        let db = downloadHistory(env)
        guard FileManager.default.fileExists(atPath: db.path) else { return .skip("None found") }
        guard let entries = count(db, "SELECT COUNT(*) FROM LSQuarantineEvent;") else { return .skip("Could not read the history") }
        return entries == 0 ? .skip("None found") : .ready(note: "\(entries) \(entries == 1 ? "entry" : "entries")")
    }

    static func clearDownloadHistory(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        let db = downloadHistory(env)
        _ = sqlite(db, "DELETE FROM LSQuarantineEvent; VACUUM;")
        let left = count(db, "SELECT COUNT(*) FROM LSQuarantineEvent;")
        return MaintenanceResult(taskID: taskID, succeeded: left == 0, message: left == 0 ? "Cleared" : "could not clear the history")
    }
}
