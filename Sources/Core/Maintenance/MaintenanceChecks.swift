import AppKit
public import Foundation
public import Platform

/// The parts of the Mac the tasks read and change, injected so tests run on a temporary home.
public struct MaintenanceEnvironment: Sendable {
    public var home: URL
    /// `getconf DARWIN_USER_DIR`, where Notification Center kept its records before macOS 15.
    public var userDir: URL?
    public var uid: uid_t
    public var trash: Trash
    public var runningBundleIDs: @Sendable () -> Set<String>
    public var memoryPressureNormal: @Sendable () -> Bool
    public var exists: @Sendable (String) -> Bool
    /// Stops a background service before its file goes to the Trash.
    public var unload: @Sendable (URL) -> Void
    public var loginItems: @Sendable () -> LoginItemsRead
    /// Removes the login items at these app paths; returns how many went, nil when System Events refused.
    public var removeLoginItems: @Sendable ([String]) -> Int?
    public var spotlight: @Sendable () -> SpotlightState
    /// What `tmutil listlocalsnapshots /` prints, or nil when it could not run.
    public var localSnapshots: @Sendable () -> String? = { LocalSnapshots.listLive() }
    /// What `prlctl list --all --info --json` prints. Only `.live` reads the real Parallels; any other environment lists none.
    public var parallelsMachines: @Sendable () -> String? = { nil }
    /// Runs `prl_disk_tool compact` on one disk. Only `.live` reaches the real tool.
    public var compactDisk: @Sendable (String) -> Bool = { _ in false }
    /// Names of running commands, lowercased, like `codex`.
    public var runningCommands: @Sendable () -> Set<String> = { [] }
    /// Runs `opencode session delete` for one chat. Only `.live` reaches the real OpenCode.
    public var deleteOpenCodeChat: @Sendable (String) -> Bool = { _ in false }
    /// Whether the installed Codex has `codex delete`.
    public var codexDeleteSupported: @Sendable () -> CodexChats.DeleteSupport = { .notInstalled }
    /// Runs `codex delete --force` for one chat. Only `.live` reaches the real Codex.
    public var deleteCodexChat: @Sendable (String) -> Bool = { _ in false }
    /// Homebrew's `brew cleanup --dry-run` list. Only `.live` asks the real Homebrew.
    public var homebrewDryRun: @Sendable () -> String? = { nil }
    /// Runs `brew cleanup` for these formulae and casks. Only `.live` reaches the real Homebrew.
    public var homebrewCleanup: @Sendable ([String]) -> Bool = { _ in false }
    /// Where a command is installed, like `npm`. Only `.live` looks on this Mac.
    public var locateCommand: @Sendable (String) -> String? = { _ in nil }
    /// The command lines of running processes.
    public var runningCommandLines: @Sendable () -> [String] = { [] }
    /// The cache folder of `npm` or `pnpm`.
    public var packageCache: @Sendable (String) -> URL? = { _ in nil }
    /// Runs a package manager's own cleanup command. Only `.live` reaches the real npm and pnpm.
    public var runPackageCommand: @Sendable (String, [String]) -> Bool = { _, _ in false }
    /// `simctl runtime list -j`. Only `.live` asks the real Xcode.
    public var simulatorRuntimes: @Sendable () -> String? = { nil }
    /// Runs `simctl runtime delete` for one runtime. Only `.live` reaches the real Xcode.
    public var deleteSimulatorRuntime: @Sendable (String) -> Bool = { _ in false }
    public var now: @Sendable () -> Date = { Date() }
    /// `hdiutil info`, as JSON. Only `.live` asks the real Mac.
    public var diskImages: @Sendable () -> String? = { nil }
    /// Runs `hdiutil detach` for one mount point. Only `.live` ejects anything.
    public var ejectDiskImage: @Sendable (String) -> Bool = { _ in false }
    /// Spotlight's `EnabledPreferenceRules`. Only `.live` reads or writes the real settings.
    public var spotlightRules: @Sendable () -> [String]? = { nil }
    public var setSpotlightRules: @Sendable ([String]) -> Bool = { _ in false }
    /// Whether an app with this bundle id is installed.
    public var appInstalled: @Sendable (String) -> Bool = { _ in true }
    /// The old App Nap and disk image tweaks that are on, and turning them off. Only `.live` touches the real ones.
    public var legacyOverrides: @Sendable () -> [String] = { [] }
    public var clearLegacyOverrides: @Sendable ([String]) -> Bool = { _ in false }

    public init(
        home: URL,
        userDir: URL?,
        uid: uid_t,
        trash: Trash,
        runningBundleIDs: @escaping @Sendable () -> Set<String>,
        memoryPressureNormal: @escaping @Sendable () -> Bool,
        exists: @escaping @Sendable (String) -> Bool,
        unload: @escaping @Sendable (URL) -> Void,
        loginItems: @escaping @Sendable () -> LoginItemsRead,
        removeLoginItems: @escaping @Sendable ([String]) -> Int?,
        spotlight: @escaping @Sendable () -> SpotlightState
    ) {
        self.home = home
        self.userDir = userDir
        self.uid = uid
        self.trash = trash
        self.runningBundleIDs = runningBundleIDs
        self.memoryPressureNormal = memoryPressureNormal
        self.exists = exists
        self.unload = unload
        self.loginItems = loginItems
        self.removeLoginItems = removeLoginItems
        self.spotlight = spotlight
    }

    public static var live: Self {
        let uid = getuid()
        var live = Self(
            home: FileManager.default.homeDirectoryForCurrentUser,
            userDir: ProcessRunner.run("/usr/bin/getconf", ["DARWIN_USER_DIR"]).map {
                URL(fileURLWithPath: $0.output.trimmingCharacters(in: .whitespacesAndNewlines), isDirectory: true)
            },
            uid: uid, trash: .system,
            runningBundleIDs: { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) },
            memoryPressureNormal: {
                // 1 is normal; 2 and 4 are warning and critical.
                var level: Int32 = 0
                var size = MemoryLayout<Int32>.size
                return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 && level <= 1
            },
            exists: { FileManager.default.isExecutableFile(atPath: $0) },
            unload: { url in _ = ProcessRunner.run("/bin/launchctl", ["bootout", "gui/\(uid)", url.path]) },
            loginItems: LoginItems.readLive, removeLoginItems: LoginItems.removeLive, spotlight: Spotlight.probeLive)
        live.parallelsMachines = { Parallels.listLive() }
        live.compactDisk = { Parallels.compactLive($0) }
        live.runningCommands = { ToolDatabases.runningCommandsLive() }
        live.deleteOpenCodeChat = { OpenCodeChats.deleteLive($0) }
        live.codexDeleteSupported = { CodexChats.supportsDeleteLive() }
        live.deleteCodexChat = { CodexChats.deleteLive($0) }
        live.homebrewDryRun = { HomebrewCleanup.dryRunLive() }
        live.homebrewCleanup = { HomebrewCleanup.cleanupLive($0) }
        live.locateCommand = { CommandSearch(home: FileManager.default.homeDirectoryForCurrentUser).locate($0) }
        live.runningCommandLines = { PackageStores.commandLinesLive() }
        live.packageCache = { PackageStores.cacheLive($0) }
        live.runPackageCommand = { PackageStores.runLive($0, $1) }
        live.simulatorRuntimes = { SimulatorRuntimes.listLive() }
        live.deleteSimulatorRuntime = { SimulatorRuntimes.deleteLive($0) }
        live.diskImages = { DiskImages.infoLive() }
        live.ejectDiskImage = { DiskImages.ejectLive($0) }
        live.spotlightRules = { SpotlightRules.readLive() }
        live.setSpotlightRules = { SpotlightRules.writeLive($0) }
        live.appInstalled = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        live.legacyOverrides = { LegacyOverrides.readLive() }
        live.clearLegacyOverrides = { LegacyOverrides.clearLive($0) }
        return live
    }
}

/// What a task would do right now, worked out before the person picks it.
public enum TaskCheck: Equatable, Sendable {
    /// Can run; `note` says what it would do, like "946 entries".
    case ready(note: String? = nil)
    /// Can run and found something broken, like "3 found".
    case found(String)
    /// Cannot run now, and why.
    case skip(String)

    public var canRun: Bool {
        if case .skip = self { return false }
        return true
    }

    public var label: String? {
        switch self {
        case .ready(let note): note
        case .found(let text), .skip(let text): text
        }
    }
}

public enum MaintenanceChecks {
    public static func check(_ task: MaintenanceTask, _ env: MaintenanceEnvironment) -> TaskCheck {
        if let tool = task.requires, !env.exists(tool) { return .skip("Not available on this Mac") }
        switch task.job {
        case .commands where task.id == "restart-spotlight": return Spotlight.check(env)
        case .commands where task.id == "purge-memory":
            return env.memoryPressureNormal() ? .skip("Not needed now") : .ready()
        case .commands, .pruneDeletedApps: return .ready()
        case .compactMailAndMessages: return DatabaseTasks.checkCompact(env)
        case .pruneNotifications: return DatabaseTasks.checkNotifications(env)
        case .clearDownloadHistory: return DatabaseTasks.checkDownloadHistory(env)
        case .removeBrokenLaunchAgents: return found(BrokenLaunchAgents.find(env).count)
        case .repairPreferences: return found(CorruptPreferences.find(env).count)
        case .removeBrokenLoginItems: return LoginItems.check(env)
        case .removeUnavailableSimulators: return Simulators.unavailableCount().map(found) ?? .skip("Could not list the simulators")
        case .deleteLocalSnapshots:
            return env.localSnapshots().map { found(LocalSnapshots.timeMachineDates(in: $0).count) }
                ?? .skip("Could not list the snapshots")
        case .reclaimVirtualMachineSpace: return Parallels.check(env)
        case .compactToolDatabases: return ToolDatabases.check(env)
        case .removeOrphanedToolSettings: return ToolSettings.check(env)
        case .removeOldOpenCodeChats: return OpenCodeChats.check(env)
        case .removeOldHomebrewVersions: return HomebrewCleanup.check(env)
        case .prunePackageCaches: return PackageStores.check(env)
        case .removeUnusedSimulatorRuntimes: return SimulatorRuntimes.check(env)
        case .ejectDiskImages: return DiskImages.check(env)
        case .pruneSpotlightRules: return SpotlightRules.check(env)
        case .restoreLegacyOverrides: return LegacyOverrides.check(env)
        case .removeOldDevinChats: return DevinChats.check(env)
        case .removeCodexChats(let pick): return CodexChats.check(pick, env)
        case .removeBrokenCommandLinks: return found(BrokenCommandLinks.find(env).count)
        }
    }

    static func found(_ count: Int) -> TaskCheck { count == 0 ? .skip("None found") : .found("\(count) found") }
}
