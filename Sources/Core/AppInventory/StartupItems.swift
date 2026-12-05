public import Foundation
public import Platform

public struct StartupItem: Identifiable, Equatable, Sendable {
    public var id: String { plist.path }
    public let label: String
    public let plist: URL
    public let program: String?
    public let isBroken: Bool
    /// Whether launchd has its program running now.
    public var isRunning = false
    /// In /Library, so it starts for everyone on this Mac. Removing it needs an administrator.
    public var forEveryone = false
    /// Turned off with `launchctl disable`: launchd will not start it until it is turned on again.
    public var isDisabled = false
    /// How it last stopped, when that was an error.
    public var lastExitStatus: Int?
    /// Who made it, from macOS's background items database.
    public var developer: String?
    /// A system background service, in /Library/LaunchDaemons.
    public var isDaemon: Bool { forEveryone && plist.deletingLastPathComponent().lastPathComponent == "LaunchDaemons" }

    public init(label: String, plist: URL, program: String?, isBroken: Bool, isRunning: Bool = false, forEveryone: Bool = false) {
        self.label = label
        self.plist = plist
        self.program = program
        self.isBroken = isBroken
        self.isRunning = isRunning
        self.forEveryone = forEveryone
    }
}

/// Programs that start when you log in: your own Launch Agents, and the ones in /Library that start for everyone.
public struct StartupItems: Sendable {
    public let home: URL

    public let trash: Trash
    public let lock: OperationLock
    /// Where programs for everyone on this Mac are set to start.
    public let systemFolders: [URL]
    /// Runs `launchctl` with these arguments: its output, or nil when it fails. Tests pass a fake.
    let launchctl: @Sendable ([String]) -> String?
    /// macOS's background items database, for login items and who made each service.
    let backgroundItems: @Sendable () -> BackgroundItems

    public init(
        home: URL,
        trash: Trash = .system,
        lock: OperationLock? = nil,
        systemFolders: [URL] = [URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")],
        launchctl: @escaping @Sendable ([String]) -> String? = Self.liveLaunchctl,
        backgroundItems: @escaping @Sendable () -> BackgroundItems = BackgroundItems.live
    ) {
        self.trash = trash
        self.lock = lock ?? OperationLock(home: home)
        self.home = home
        self.systemFolders = systemFolders.map(\.standardizedFileURL)
        self.launchctl = launchctl
        self.backgroundItems = backgroundItems
    }

    public static let liveLaunchctl: @Sendable ([String]) -> String? = { arguments in
        guard let result = ProcessRunner.run("/bin/launchctl", arguments, timeout: 10), result.status == 0 else { return nil }
        return result.output
    }

    /// The app login items macOS lists in System Settings, which only System Settings may switch on or off.
    public func loginItems() -> [BackgroundItems.LoginItem] { backgroundItems().loginItems }

    public func list() -> [StartupItem] {
        let listed = launchctl(["list"]) ?? ""
        let running = Self.runningLabels(launchctlList: listed)
        let exits = Self.exitStatuses(launchctlList: listed)
        let userOff = Self.disabledLabels(launchctl(["print-disabled", "gui/\(getuid())"]) ?? "")
        let systemOff = Self.disabledLabels(launchctl(["print-disabled", "system"]) ?? "")
        let developers = backgroundItems().developerByPlist
        let mine = items(in: home.appendingPathComponent("Library/LaunchAgents", isDirectory: true), running: running)
        let everyone = systemFolders.flatMap { folder in
            items(in: folder, running: running).map { item in
                var item = item
                item.forEveryone = true
                return item
            }
        }
        return (mine + everyone).map { item in
            var item = item
            item.isDisabled = (item.isDaemon ? systemOff : userOff).contains(item.label)
            item.lastExitStatus = item.isRunning ? nil : exits[item.label]
            item.developer = developers[item.plist.path]
            return item
        }
    }

    /// Labels `launchctl print-disabled` lists as disabled.
    static func disabledLabels(_ output: String) -> Set<String> {
        Set(
            output.split(separator: "\n").compactMap { line in
                let parts = line.trimmingCharacters(in: .whitespaces).components(separatedBy: "\" => ")
                guard parts.count == 2, parts[0].hasPrefix("\""), parts[1].hasPrefix("disabled") || parts[1].hasPrefix("true") else {
                    return nil
                }
                return String(parts[0].dropFirst())
            })
    }

    /// The last exit status of each job that is not running, when it was not 0: the Status column of `launchctl list`.
    static func exitStatuses(launchctlList output: String) -> [String: Int] {
        var statuses: [String: Int] = [:]
        for line in output.split(separator: "\n").dropFirst() {
            let columns = line.split(separator: "\t")
            guard columns.count == 3, columns[0] == "-", let status = Int(columns[1]), status != 0 else { continue }
            statuses[String(columns[2])] = status
        }
        return statuses
    }

    private func items(in folder: URL, running: Set<String>) -> [StartupItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "plist" }.compactMap { file in
            guard let plist = NSDictionary(contentsOf: file) as? [String: Any] else { return nil }
            let label = plist["Label"] as? String ?? file.deletingPathExtension().lastPathComponent
            let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
            // No program means the agent starts nothing (some apps leave empty stubs behind).
            let broken = program.map { $0.hasPrefix("/") && !FileManager.default.fileExists(atPath: $0) } ?? true
            return StartupItem(label: label, plist: file, program: program, isBroken: broken, isRunning: running.contains(label))
        }
        .sorted { ($0.isBroken ? 0 : 1, $0.label) < ($1.isBroken ? 0 : 1, $1.label) }
    }

    /// Labels with a process in `launchctl list` output: a number in the PID column.
    static func runningLabels(launchctlList output: String) -> Set<String> {
        Set(
            output.split(separator: "\n").dropFirst().compactMap { line in
                let columns = line.split(separator: "\t")
                return columns.count == 3 && Int(columns[0]) != nil ? String(columns[2]) : nil
            })
    }

    /// Stops the agent and moves its plist to the Trash. Every check runs before the job is stopped, so a refused
    /// removal leaves the agent exactly as it was. macOS's own agents and linked plists are never touched.
    public func remove(_ item: StartupItem) throws {
        switch try lock.run("Apps", { try removeHoldingLock(item) }) {
        case .done: return
        case .busy(let holder): throw StartupRemovalError(message: "another cleanup is running (\(holder))")
        }
    }

    private func removeHoldingLock(_ item: StartupItem) throws {
        let folder = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true).standardizedFileURL
        let plist = item.plist.standardizedFileURL
        guard !item.label.hasPrefix("com.apple.") else { throw StartupRemovalError(message: "\(item.label) is part of macOS") }
        guard plist.deletingLastPathComponent() == folder, plist.pathExtension == "plist",
            let values = try? plist.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
            values.isRegularFile == true, values.isSymbolicLink != true
        else { throw StartupRemovalError(message: "\(plist.lastPathComponent) is not a plain file in ~/Library/LaunchAgents") }
        _ = ProcessRunner.run("/bin/launchctl", ["bootout", "gui/\(getuid())", plist.path])
        _ = try trash.move(plist)
        OperationsLog(home: home).append([.init(area: "Startup Items", action: "trashed", bytes: 0, path: plist.path)])
    }

    /// Stops each item for everyone and moves its file to the person's Trash, after macOS asks for an administrator's
    /// password, once for all of them. Every item is checked first, so a refused item stops the whole removal before the
    /// prompt; the script checks each file again before it moves.
    public func removeForEveryone(_ items: [StartupItem], shell: any AdminShell = AdminHelper()) throws {
        let rootItems = try items.enumerated().map { index, item -> RootRemoval.Item in
            let plist = item.plist.standardizedFileURL
            let folder = plist.deletingLastPathComponent()
            guard item.forEveryone, !item.label.hasPrefix("com.apple.") else {
                throw StartupRemovalError(message: "\(item.label) is part of macOS")
            }
            guard systemFolders.contains(folder), plist.pathExtension == "plist",
                let values = try? plist.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                values.isRegularFile == true, values.isSymbolicLink != true, let identity = FileIdentity(of: plist)
            else { throw StartupRemovalError(message: "\(plist.lastPathComponent) is not a plain file in \(folder.path)") }
            return RootRemoval.Item(id: String(index), path: item.plist.path, identity: identity, toTrash: true)
        }
        let commands = RootRemoval.commands(for: rootItems)
        // Holds the same lock as every other removal, so this never runs beside a clean or an uninstall.
        switch lock.run("Apps", { shell.run(commands) }) {
        case .done(let output):
            guard let output else { throw StartupRemovalError(message: "The password was not given") }
            let results = RootRemoval.results(output: output)
            if let stuck = rootItems.firstIndex(where: { if case .removed = results[$0.id] { false } else { true } }) {
                throw StartupRemovalError(message: "\(items[stuck].label) could not be removed")
            }
            OperationsLog(home: home).append(rootItems.map { .init(area: "Startup Items", action: "trashed", bytes: 0, path: $0.path) })
        case .busy(let holder): throw StartupRemovalError(message: "another cleanup is running (\(holder))")
        }
    }

}
