import Foundation
public import Platform

/// A fixed maintenance task: exact programs and arguments, never built from user input.
public struct MaintenanceTask: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// When to run it or what it does, in a few plain words.
    public let detail: String
    public let group: Group
    public let needsAdmin: Bool
    public let job: Job
    /// A tool the task runs; without it the task is shown as not available.
    public let requires: String?

    /// The cards of the Optimize screen, in the order they are laid out.
    public enum Group: String, CaseIterable, Sendable {
        case maintenance, databases, dockFontsNetwork, launchSpeed, searchAndPreviews, developerTools, aiTools

        public var title: String {
            switch self {
            case .maintenance: "Maintenance"
            case .databases: "Databases"
            case .dockFontsNetwork: "Quick fixes"
            case .launchSpeed: "Launch speed"
            case .searchAndPreviews: "Search and previews"
            case .developerTools: "Developer tools"
            case .aiTools: "AI tools"
            }
        }
    }

    /// What a task does: fixed commands, or work done in code.
    public enum Job: Equatable, Sendable {
        case commands([[String]])
        /// Unregisters apps Launch Services still lists at paths that no longer exist.
        case pruneDeletedApps
        case compactMailAndMessages
        case pruneNotifications
        case clearDownloadHistory
        case removeBrokenLaunchAgents
        case repairPreferences
        case removeBrokenLoginItems
        /// Deletes simulators no installed Xcode can run, with Xcode's own tool.
        case removeUnavailableSimulators
        /// Deletes Time Machine's local snapshots, one by one by date. macOS update snapshots are never touched.
        case deleteLocalSnapshots
        /// Compacts the disks of shut-down Parallels machines with Parallels' own tool.
        case reclaimVirtualMachineSpace
        /// Compacts the SQLite databases of AI tools that are closed.
        case compactToolDatabases
        /// Removes MCP servers and hooks of programs that are gone from AI tools' settings.
        case removeOrphanedToolSettings
        /// Removes OpenCode chats over 3 months old with OpenCode's own command.
        case removeOldOpenCodeChats
        /// Removes old versions of Homebrew formulae and casks with Homebrew's own cleanup.
        case removeOldHomebrewVersions
        /// Removes npm and pnpm cache data no project uses, with their own commands.
        case prunePackageCaches
        /// Removes simulator runtimes not used for three months with Xcode's own command.
        case removeUnusedSimulatorRuntimes
        /// Ejects disk images you opened that are still mounted.
        case ejectDiskImages
        /// Moves command links that point at nothing to the Trash.
        case removeBrokenCommandLinks
        /// Removes apps that are gone from Spotlight's list of apps to show results from.
        case pruneSpotlightRules
        /// Turns App Nap and disk image checks back on.
        case restoreLegacyOverrides
        /// Removes Devin chats with no activity for 3 months.
        case removeOldDevinChats
        /// Removes Codex chats with Codex's own `codex delete`.
        case removeCodexChats(CodexChats.Pick)
    }

    /// The commands of a `.commands` task; empty otherwise.
    public var commands: [[String]] {
        if case .commands(let commands) = job { return commands }
        return []
    }

    public init(
        id: String, title: String, detail: String, group: Group = .maintenance, needsAdmin: Bool, job: Job, requires: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.group = group
        self.needsAdmin = needsAdmin
        self.job = job
        self.requires = requires
    }

    public init(id: String, title: String, detail: String, needsAdmin: Bool, commands: [[String]]) {
        self.init(id: id, title: title, detail: detail, needsAdmin: needsAdmin, job: .commands(commands))
    }
}

public struct MaintenanceResult: Equatable, Sendable {
    public let taskID: String
    public let succeeded: Bool
    public let message: String?

    public init(taskID: String, succeeded: Bool, message: String?) {
        self.taskID = taskID
        self.succeeded = succeeded
        self.message = message
    }
}

public enum MaintenanceRunner {
    /// Tasks that need no password, run directly. Call off the main thread.
    public static func runUserTasks(
        _ tasks: [MaintenanceTask], environment: MaintenanceEnvironment = .live, lock: OperationLock = .forCurrentUser
    ) -> [MaintenanceResult] {
        let chosen = tasks.filter { !$0.needsAdmin }
        switch lock.run("Optimize", { chosen.map { run($0, environment) } }) {
        case .done(let results): return results
        case .busy(let holder): return busy(chosen, holder: holder)
        }
    }

    static func busy(_ tasks: [MaintenanceTask], holder: String) -> [MaintenanceResult] {
        tasks.map { MaintenanceResult(taskID: $0.id, succeeded: false, message: "Wait for \(holder) to finish") }
    }

    /// Every task checks again right before it runs, so one that is no longer needed or allowed is skipped.
    private static func run(_ task: MaintenanceTask, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        let check = MaintenanceChecks.check(task, env)
        guard check.canRun else { return MaintenanceResult(taskID: task.id, succeeded: false, message: check.label) }
        switch task.job {
        case .commands(let commands): return runCommands(commands, taskID: task.id)
        case .pruneDeletedApps: return LaunchServicesPrune.run(taskID: task.id)
        case .compactMailAndMessages: return DatabaseTasks.compact(taskID: task.id, env)
        case .pruneNotifications: return DatabaseTasks.pruneNotifications(taskID: task.id, env)
        case .clearDownloadHistory: return DatabaseTasks.clearDownloadHistory(taskID: task.id, env)
        case .removeBrokenLaunchAgents: return BrokenLaunchAgents.remove(taskID: task.id, env)
        case .repairPreferences: return CorruptPreferences.remove(taskID: task.id, env)
        case .removeBrokenLoginItems: return LoginItems.remove(taskID: task.id, env)
        case .removeUnavailableSimulators: return runCommands([[Simulators.simctl, "delete", "unavailable"]], taskID: task.id)
        case .deleteLocalSnapshots: return MaintenanceResult(taskID: task.id, succeeded: false, message: "Needs your password")
        case .reclaimVirtualMachineSpace: return Parallels.reclaim(taskID: task.id, env)
        case .compactToolDatabases: return ToolDatabases.compact(taskID: task.id, env)
        case .removeOrphanedToolSettings: return ToolSettings.remove(taskID: task.id, env)
        case .removeOldOpenCodeChats: return OpenCodeChats.remove(taskID: task.id, env)
        case .removeOldHomebrewVersions: return HomebrewCleanup.remove(taskID: task.id, env)
        case .prunePackageCaches: return PackageStores.prune(taskID: task.id, env)
        case .removeUnusedSimulatorRuntimes: return SimulatorRuntimes.remove(taskID: task.id, env)
        case .ejectDiskImages: return DiskImages.eject(taskID: task.id, env)
        case .removeBrokenCommandLinks: return BrokenCommandLinks.remove(taskID: task.id, env)
        case .pruneSpotlightRules: return SpotlightRules.prune(taskID: task.id, env)
        case .restoreLegacyOverrides: return LegacyOverrides.restore(taskID: task.id, env)
        case .removeOldDevinChats: return DevinChats.remove(taskID: task.id, env)
        case .removeCodexChats(let pick): return CodexChats.remove(pick, taskID: task.id, env)
        }
    }

    private static func runCommands(_ commands: [[String]], taskID: String) -> MaintenanceResult {
        let failures = commands.compactMap { command -> String? in
            guard let result = ProcessRunner.run(command[0], Array(command.dropFirst())) else { return "could not start \(command[0])" }
            // killall exits 1 when the process was not running; that is not a failure here.
            if result.status == 0 || command[0].hasSuffix("/killall") { return nil }
            return "\(URL(fileURLWithPath: command[0]).lastPathComponent) exited with \(result.status)"
        }
        return MaintenanceResult(taskID: taskID, succeeded: failures.isEmpty, message: failures.first)
    }

    /// Tasks that need an administrator, through the admin helper: no password once it is set up.
    public static func runAdminTasks(
        _ tasks: [MaintenanceTask],
        environment: MaintenanceEnvironment = .live,
        lock: OperationLock = .forCurrentUser,
        shell: any AdminShell = AdminHelper()
    ) -> [MaintenanceResult] {
        let admin = tasks.filter { $0.needsAdmin && MaintenanceChecks.check($0, environment).canRun }
        guard !admin.isEmpty else { return [] }
        switch lock.run("Optimize", { shell.run(admin.map { helperCommand(for: $0, environment) }) }) {
        case .done(let output):
            guard let output else {
                return admin.map { MaintenanceResult(taskID: $0.id, succeeded: false, message: "Admin access was not given") }
            }
            return adminResults(output: output, tasks: admin)
        case .busy(let holder): return busy(admin, holder: holder)
        }
    }

    /// The helper command that runs a task as root. Local snapshots are listed now, right before they go.
    static func helperCommand(for task: MaintenanceTask, _ environment: MaintenanceEnvironment) -> [String] {
        guard task.job == .deleteLocalSnapshots else { return ["task", task.id] }
        return ["task", task.id] + (environment.localSnapshots().map(LocalSnapshots.timeMachineDates(in:)) ?? [])
    }

    /// Reads the per-task lines the admin script prints. A task without an `OK` line did not succeed.
    static func adminResults(output: String, tasks: [MaintenanceTask]) -> [MaintenanceResult] {
        let lines = Set(output.split(whereSeparator: \.isNewline).map(String.init))
        return tasks.map { task in
            let succeeded = lines.contains("OK " + task.id)
            return MaintenanceResult(taskID: task.id, succeeded: succeeded, message: succeeded ? nil : "did not finish")
        }
    }
}
