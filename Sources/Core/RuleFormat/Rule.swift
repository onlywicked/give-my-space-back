public import Foundation

/// A cleanup rule: where to look, how safe it is, and when to keep what it finds.
public struct Rule: Equatable, Sendable {
    public var id: String
    public var name: String
    public var version: Int
    public var category: RuleCategory
    public var description: String
    public var safety: Safety
    public var rebuild: String?
    /// For a manual rule: the tool's own command that frees this space, like docker system prune.
    public var manage: String?
    public var find: FindSpec
    public var modifiers: FindModifiers
    public var keepIf: [GuardSpec]
    /// False for rules people turn on themselves in Rules, like old chats. Settings can switch any rule on or off.
    public var enabledByDefault: Bool
    /// Cleans system places with an administrator's password: logs, crash reports and caches outside the home folder.
    public var admin: Bool
    /// Its items are installers: each says when the app it installs is already on this Mac.
    public var marksInstalled = false
    /// Its items are files an app may still be writing, like a live log: each is emptied where it is, never moved.
    public var emptiesInPlace = false

    public init(
        id: String,
        name: String,
        version: Int,
        category: RuleCategory,
        description: String,
        safety: Safety,
        rebuild: String?,
        find: FindSpec,
        modifiers: FindModifiers = FindModifiers(),
        keepIf: [GuardSpec],
        enabledByDefault: Bool = true,
        manage: String? = nil,
        admin: Bool = false
    ) {
        self.admin = admin
        self.manage = manage
        self.enabledByDefault = enabledByDefault
        self.modifiers = modifiers
        self.id = id
        self.name = name
        self.version = version
        self.category = category
        self.description = description
        self.safety = safety
        self.rebuild = rebuild
        self.find = find
        self.keepIf = keepIf
    }
}

/// The section a rule's items appear under in Clean, in display order. AI tools have their own tab.
public enum RuleCategory: String, CaseIterable, Sendable, Codable {
    case developer
    case appCaches = "app-caches"
    case browsers, communication, design, logs, installers, leftovers, system, trash
    case aiTools = "ai-tools"

    /// Names from before the sections, still accepted in custom rules.
    public static let aliases: [String: Self] = [
        "caches": .appCaches, "apps": .leftovers, "downloads": .installers, "maintenance": .system,
    ]

    public init?(name: String) {
        guard let category = Self(rawValue: name) ?? Self.aliases[name] else { return nil }
        self = category
    }

    public var title: String {
        switch self {
        case .developer: "Developer"
        case .appCaches: "App caches"
        case .browsers: "Browsers"
        case .communication: "Chat and calls"
        case .design: "Design tools"
        case .logs: "Logs"
        case .installers: "Installers"
        case .leftovers: "Leftovers of deleted apps"
        case .system: "System"
        case .trash: "Trash"
        case .aiTools: "AI tools"
        }
    }
}

public enum Safety: String, Sendable, Codable {
    case safe
    case checkFirst = "check-first"
    /// Shown with its size only: its own tool manages it, so the app never removes it.
    case manual
}

public enum FindSpec: Equatable, Sendable {
    /// Fixed places under the home folder, each starting with `~/`. Globs `*` and `**` allowed.
    case paths([String])
    /// A folder with an exact name that sits next to one of the marker files, inside project roots.
    case directory(name: String, nextToAny: [String])
    /// Globs relative to each git project inside the project roots, like `.claude/worktrees/*`.
    case projectPaths([String])
    /// Folders inside the project roots that hold this tag file, like `CACHEDIR.TAG`: a tool's own mark that the
    /// whole folder is a cache it makes again.
    case tagged(String)
}

/// Narrow what `find` matched: only items older than a duration, and never the newest few.
public struct FindModifiers: Equatable, Sendable {
    public var olderThan: RuleDuration?
    public var keepNewest: Int?
    /// Only items named by an app's bundle id whose app is not installed: leftovers of deleted apps.
    public var ownerNotInstalled: Bool
    /// Only git worktrees that still hold uncommitted work. Rules for finished worktrees keep those, so this is how a
    /// rule finds the ones left idle.
    public var onlyUncommitted: Bool
    /// Only items whose recorded folder or file, read from JSON in or inside them, no longer exists.
    public var recordedPathGone: RecordedPath?
    /// Only files whose whole contents are the start of a newer, longer file next to them: an older copy of a chat that
    /// was continued in a new file.
    public var containedInNewer: Bool
    /// Only items of a tool that is gone: none of its apps installed and none of its commands found.
    public var unlessInstalled: ToolPresence?
    /// Only items of a tool that is here: one of its apps installed or one of its commands found.
    public var ifInstalled: ToolPresence?
    /// Only items named after a Codex chat id that no saved chat has any more.
    public var codexChatGone: Bool
    /// Only folders a Codex chat worked in, with no pinned or recent chat and no git history.
    public var codexProject: Bool
    /// Only items no settings or project file names.
    public var unlessReferenced: References?
    /// Only items taking more than this many bytes on disk.
    public var largerThan: Int64?
    /// Date files by the last time written inside them, like a chat's last message, instead of when the file changed.
    public var datedBy: DatedBy?

    public init(
        olderThan: RuleDuration? = nil,
        keepNewest: Int? = nil,
        ownerNotInstalled: Bool = false,
        onlyUncommitted: Bool = false,
        recordedPathGone: RecordedPath? = nil,
        containedInNewer: Bool = false,
        unlessInstalled: ToolPresence? = nil,
        codexChatGone: Bool = false,
        codexProject: Bool = false,
        unlessReferenced: References? = nil
    ) {
        self.olderThan = olderThan
        self.keepNewest = keepNewest
        self.ownerNotInstalled = ownerNotInstalled
        self.onlyUncommitted = onlyUncommitted
        self.recordedPathGone = recordedPathGone
        self.containedInNewer = containedInNewer
        self.unlessInstalled = unlessInstalled
        self.codexChatGone = codexChatGone
        self.codexProject = codexProject
        self.unlessReferenced = unlessReferenced
    }
}

/// How to tell a tool is still on this Mac: its apps' bundle ids, the commands it puts on the PATH, and places only it
/// creates, like an editor extension folder (`~/` or absolute, with `*` for any name).
public struct ToolPresence: Equatable, Sendable {
    public let apps: [String]
    public let commands: [String]
    public let paths: [String]

    public init(apps: [String] = [], commands: [String] = [], paths: [String] = []) {
        self.apps = apps
        self.commands = commands
        self.paths = paths
    }
}

public enum GuardSpec: Equatable, Sendable {
    case gitTracked
    case inUse
    /// Keeps the item while a running program runs from a file inside it.
    case runningFrom
    /// Keeps the item while the app whose bundle id names a folder in its path is running, like
    /// `~/Library/Caches/<bundle id>/...`.
    case ownerRunning
    case openedWithin(RuleDuration)
    case appRunning(bundleID: String)
    /// Keeps a git worktree with uncommitted or untracked changes, or whose git state cannot be read.
    case uncommittedChanges
    /// Keeps a git worktree whose commits are on no other branch or remote.
    case uniqueCommits
    /// Keeps a git worktree that is locked.
    case worktreeLocked
    /// Keeps a git worktree with initialized submodules, whose git data removing the worktree would lose.
    case submodules
    /// Keeps the item a symlink at this `~/` path points to or into, like the build a command runs.
    case linkedFrom(String)
}

public struct RuleError: Error, Equatable, CustomStringConvertible, Sendable {
    public let file: URL
    public let message: String

    public init(file: URL, message: String) {
        self.file = file
        self.message = message
    }

    public var description: String { "\(file.path): \(message)" }
}
