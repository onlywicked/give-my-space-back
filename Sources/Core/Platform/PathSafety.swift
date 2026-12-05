public import Foundation

public enum PathVerdict: Equatable, Sendable {
    case ok
    case refused(String)
}

/// Engine invariants every rule from every source goes through: stay inside home,
/// never through a symlink, never into protected places.
public struct PathSafety: Sendable {
    public static let protectedRelativePaths = [
        "Library/Keychains",
        "Library/Mobile Documents",
        "Library/Application Support/com.apple.TCC",
        "Library/Mail",
        "Library/Messages",
        "Pictures/Photos Library.photoslibrary",
        ".ssh",
        ".gnupg",
        // GiveMySpaceBack's own settings, Never Clean list and operation lock.
        "Library/Application Support/GiveMySpaceBack",
        // AI tools' own work: plans, tasks, skills, plugins, memories, live chats and their databases. Old chats are
        // offered from their own folders (projects, archived_sessions), never these.
        ".claude/plans", ".claude/tasks", ".claude/plugins", ".claude/skills", ".claude/backups",
        ".codex/sessions", ".codex/sqlite", ".codex/memories", ".codex/plugins", ".grok/sessions",
        // Cloud sign-ins and machine learning models people trained or downloaded on purpose.
        ".azure", ".cache/torch", ".cache/wandb", ".cache/whisper",
    ]

    /// The one place inside a protected folder that may be cleaned: iCloud Drive's Trash, whose items are already
    /// deleted from iCloud Drive and only wait there. The folder itself always stays.
    public static let iCloudTrash = "Library/Mobile Documents/.Trash"

    public let home: URL
    /// Where `/` is. Tests and rule fixtures give a folder of their own.
    public let systemRoot: URL
    /// This user's own folder of caches and temporary files outside the home (`/var/folders/<..>/<..>`), which rules
    /// name as `%user-folders/`. Nil refuses everything there; only Clean passes it.
    public let userFolders: URL?

    public init(home: URL, systemRoot: URL = URL(fileURLWithPath: "/"), userFolders: URL? = nil) {
        self.home = home.standardizedFileURL
        self.systemRoot = systemRoot.standardizedFileURL
        self.userFolders = userFolders
    }

    /// The parent of `DARWIN_USER_CACHE_DIR`: the per-user folder macOS makes, which holds `C`, `T` and `X`.
    public static var liveUserFolders: URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return nil }
        let cache = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: cache, isDirectory: true).deletingLastPathComponent()
    }

    public func check(_ url: URL) -> PathVerdict {
        if let userFolders, let verdict = checkUserFolder(url, root: userFolders) { return verdict }
        let homeParts = home.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else {
            return parts == homeParts ? .refused("the home folder itself") : .refused("outside the home folder")
        }
        let relative = Array(parts.dropFirst(homeParts.count))
        // macOS disks are usually case-insensitive, so ~/library/keychains is ~/Library/Keychains.
        let folded = relative.map { $0.lowercased() }
        let trashParts = Self.iCloudTrash.lowercased().split(separator: "/").map(String.init)
        let inICloudTrash = folded.count > trashParts.count && Array(folded.prefix(trashParts.count)) == trashParts
        for protected in Self.protectedRelativePaths where !(inICloudTrash && protected == "Library/Mobile Documents") {
            let protectedParts = protected.lowercased().split(separator: "/").map(String.init)
            if folded.count >= protectedParts.count, Array(folded.prefix(protectedParts.count)) == protectedParts {
                return .refused("protected location ~/\(protected)")
            }
        }
        // The path and every ancestor below home must be real folders or files, not symlinks.
        var current = home
        for part in relative {
            current.appendPathComponent(part)
            if (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return .refused("symlink at \(current.path)")
            }
        }
        return .ok
    }
}

extension PathSafety {
    /// Nil when `url` is not in this user's folders. Inside them, an item at least two levels down (never `C`, `T` or
    /// `X` themselves) whose path below the root has no symlink, in a root this user owns.
    func checkUserFolder(_ url: URL, root: URL) -> PathVerdict? {
        let rootParts = Self.privateSpelling(root.standardizedFileURL.pathComponents)
        let parts = Self.privateSpelling(url.standardizedFileURL.pathComponents)
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
        guard parts.count >= rootParts.count + 2 else { return .refused("a folder macOS keeps for this user") }
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_uid == getuid() else { return .refused("not this user's folder") }
        var current = root
        for part in parts.dropFirst(rootParts.count) {
            current.appendPathComponent(part)
            if (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return .refused("symlink at \(current.path)")
            }
        }
        return .ok
    }
}
