import Foundation
import Platform

/// Codex's saved chats, known by their rollout files: `rollout-<time>-<chat id>.jsonl`, compressed or not, in `sessions`
/// or `archived_sessions`. Deleting a chat in Codex removes its rollout.
struct CodexChats {
    /// Chat ids with a rollout; nil when Codex keeps no sessions folder, so nothing proves a chat is gone.
    let ids: Set<String>?

    init(home: URL) {
        let codex = home.appendingPathComponent(".codex", isDirectory: true)
        let sessions = codex.appendingPathComponent("sessions", isDirectory: true)
        guard FileManager.default.fileExists(atPath: sessions.path) else {
            ids = nil
            return
        }
        var found = Set<String>()
        for folder in [sessions, codex.appendingPathComponent("archived_sessions", isDirectory: true)] {
            let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            while let url = walk?.nextObject() as? URL {
                if let id = Self.chatID(inRollout: url.lastPathComponent) { found.insert(id) }
            }
        }
        ids = found
    }

    /// The 36-character id at the end of a rollout file's name.
    static func chatID(inRollout name: String) -> String? {
        guard name.hasPrefix("rollout-") else { return nil }
        var stem = Substring(name)
        for suffix in [".zst", ".jsonl"] where stem.hasSuffix(suffix) { stem = stem.dropLast(suffix.count) }
        let id = String(stem.suffix(36))
        return UUID(uuidString: id) == nil ? nil : id.lowercased()
    }

    /// Whether `url` is named after a chat id that no rollout has.
    func isGone(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard let ids, UUID(uuidString: name) != nil else { return false }
        return !ids.contains(name)
    }
}

/// The working folders of Codex's chats, from its newest `state_<n>.sqlite`: for each folder, whether any of its chats is
/// pinned and when the newest one last changed.
struct CodexProjects {
    struct Use {
        let pinned: Bool
        let lastActive: Date
    }

    /// Nil when Codex's chat list could not be read, so no folder is called one of its projects.
    let folders: [String: Use]?
    static let recent: TimeInterval = 30 * 86_400

    init(home: URL) {
        let codex = home.appendingPathComponent(".codex", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: codex.path)) ?? []
        let newest = names.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"), let version = Int(name.dropFirst(6).dropLast(7)) else { return nil }
            return (version, name)
        }
        .max { $0.0 < $1.0 }
        guard let newest,
            let result = ProcessRunner.run(
                "/usr/bin/sqlite3",
                [
                    "-batch", "-noheader", "-separator", "\u{1F}", "-cmd", ".timeout 3000", codex.appendingPathComponent(newest.1).path,
                    "SELECT cwd, max(is_pinned), max(updated_at) FROM threads GROUP BY cwd;",
                ], timeout: 20),
            result.status == 0
        else {
            folders = nil
            return
        }
        var found: [String: Use] = [:]
        for line in result.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\u{1F}", omittingEmptySubsequences: false)
            guard parts.count == 3, let seconds = Double(parts[2]) else { continue }
            found[URL(fileURLWithPath: String(parts[0])).standardizedFileURL.path] = Use(
                pinned: parts[1] != "0", lastActive: Date(timeIntervalSince1970: seconds))
        }
        folders = found
    }

    /// A folder a Codex chat worked in, with no pinned chat, none active in the last 30 days, and no git history.
    func isIdleProject(_ url: URL, now: Date) -> Bool {
        guard let use = folders?[url.standardizedFileURL.path], !use.pinned, now.timeIntervalSince(use.lastActive) > Self.recent else {
            return false
        }
        return !FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
    }
}
