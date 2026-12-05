public import AppInventory
import AppKit
public import Foundation
public import Observation
public import Platform

/// What one uninstall removed, for the screen that follows it.
public struct UninstallSummary: Equatable, Sendable {
    public struct App: Equatable, Sendable, Identifiable {
        public var id: String { trashURL ?? name }
        public let name: String
        public let bytes: Int64
        /// Leftover files that went with the app.
        public let files: Int
        /// Where the app is now, to show its icon.
        public let trashURL: String?

        public init(name: String, bytes: Int64, files: Int, trashURL: String?) {
            self.name = name
            self.bytes = bytes
            self.files = files
            self.trashURL = trashURL
        }
    }

    public init(
        apps: [App], trashURLs: [String], failed: [UninstallOutcome.Failure], alreadyGone: Int = 0, reappeared: [String] = []
    ) {
        self.apps = apps
        self.trashURLs = trashURLs
        self.failed = failed
        self.alreadyGone = alreadyGone
        self.reappeared = reappeared
    }

    /// Largest first.
    public let apps: [App]
    public let trashURLs: [String]
    public let failed: [UninstallOutcome.Failure]
    /// Chosen leftovers that were gone before the uninstall ran.
    public let alreadyGone: Int
    /// Moved to the Trash, then back in place right after.
    public let reappeared: [String]
    public var bytes: Int64 { apps.reduce(0) { $0 + $1.bytes } }
}

/// Apps tab: uninstall apps with their leftovers, clear an app's data, and manage startup items.
@MainActor @Observable
public final class AppsModel {
    public enum Section: String, CaseIterable, Sendable {
        case uninstall = "Uninstall"
        case updates = "Updates"
        case startup = "Startup Items"
        case commandLineTools = "Command Line Tools"
    }

    public enum Sort: String, CaseIterable, Identifiable, Sendable {
        case leastUsed = "Least used"
        case largest = "Largest"
        case recentlyInstalled = "Recently installed"
        case name = "Name"
        public var id: Self { self }
    }

    /// How startup items are ordered.
    public enum StartupSort: String, CaseIterable, Identifiable, Sendable {
        /// Problems first, then running, then the rest.
        case status = "Status"
        case name = "Name"
        public var id: Self { self }
    }

    /// Which apps the list shows.
    public enum Filter: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case running = "Running"
        case outdated = "Outdated"
        case homebrew = "Homebrew"
        case external = "External"
        case unused = "Not opened in 6 months"
        case intel = "Intel only"
        public var id: Self { self }
    }

    public var section: Section = .uninstall
    public var filter: Filter = .all
    /// Apps whose code runs only on Intel processors, read once per load.
    public private(set) var intelOnly: Set<String> = []
    public var startupSort: StartupSort = .status
    public var sort: Sort = .leastUsed
    public private(set) var apps: [InstalledApp] = []
    public private(set) var startupItems: [StartupItem] = []
    /// App login items from System Settings, which only System Settings may switch on or off.
    public private(set) var loginItems: [BackgroundItems.LoginItem] = []
    public private(set) var isLoading = false
    /// Apps described so far while the list loads, newest last.
    public private(set) var foundSoFar: [InstalledApp] = []
    /// Each load's number, so a stopped one's results are dropped, and its signal, so its scan ends.
    private var loadGeneration = 0
    private var loadStop: StopSignal?
    /// How many apps the scan looks at, once known.
    public private(set) var expectedCount = 0
    /// Apps are found only when the person asks, so opening the tab reads nothing.
    public private(set) var hasLoaded = false
    public private(set) var isRemoving = false
    public private(set) var lastOutcome: UninstallOutcome?
    /// Set after an uninstall until the person leaves its summary.
    public var lastUninstall: UninstallSummary?
    public var selected: Set<String> = []
    public var selectedStartup: Set<String> = []
    /// Leftovers the person unticked. Check-first leftovers start unticked.
    public private(set) var excludedLeftovers: Set<String> = []
    public var search = ""
    public var startupSearch = ""

    public let inventory: AppInventory
    public let startup: StartupItems
    /// The Command Line Tools section, listed the first time it is opened.
    public let tools: CommandLineToolsModel
    /// Apps dragged to the Trash that left data behind.
    public let trashed: TrashedAppsModel
    /// The Updates section, read the first time it is opened.
    public let updates: AppUpdatesModel
    private let makeState: @Sendable () -> any SystemState

    public init(
        inventory: AppInventory = .standard(),
        startup: StartupItems = StartupItems(home: FileManager.default.homeDirectoryForCurrentUser),
        tools: CommandLineToolsModel = CommandLineToolsModel(),
        trashed: TrashedAppsModel? = nil,
        updates: AppUpdatesModel? = nil,
        state: @escaping @Sendable () -> any SystemState = { LiveSystemState() }
    ) {
        self.tools = tools
        let source = tools.source
        self.trashed = trashed ?? TrashedAppsModel(inventory: inventory, state: state) { source.forgetCask(ofApp: $0) }
        self.updates = updates ?? AppUpdatesModel()
        self.inventory = inventory
        self.startup = startup
        self.makeState = state
    }

    /// The startup items whose label or program contains the search.
    public var visibleStartupItems: [StartupItem] {
        let query = startupSearch.lowercased()
        let shown =
            query.isEmpty
            ? startupItems
            : startupItems.filter { $0.label.lowercased().contains(query) || $0.program?.lowercased().contains(query) == true }
        switch startupSort {
        case .status:
            func rank(_ item: StartupItem) -> Int { item.isBroken || item.program == nil ? 0 : item.isRunning ? 1 : 2 }
            return shown.sorted { (rank($0), $0.label) < (rank($1), $1.label) }
        case .name: return shown.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        }
    }

    public var visibleApps: [InstalledApp] {
        let query = search.lowercased()
        let searched = query.isEmpty ? apps : apps.filter { $0.name.lowercased().contains(query) || $0.bundleID.contains(query) }
        let shown: [InstalledApp]
        switch filter {
        case .all: shown = searched
        case .running: shown = searched.filter(\.isRunning)
        case .outdated:
            let outdated = Set(updates.updates.map { $0.app.standardizedFileURL.path })
            shown = searched.filter { outdated.contains($0.url.standardizedFileURL.path) }
        case .homebrew: shown = searched.filter(\.fromHomebrew)
        case .external: shown = searched.filter(\.isExternal)
        case .unused: shown = searched.filter(\.isStale)
        case .intel: shown = searched.filter { intelOnly.contains($0.id) }
        }
        switch sort {
        case .leastUsed: return shown.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        case .largest: return shown.sorted { uninstallBytes($0) > uninstallBytes($1) }
        case .recentlyInstalled: return shown.sorted { ($0.installed ?? .distantPast) > ($1.installed ?? .distantPast) }
        case .name: return shown.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// What an empty filter says.
    public var filterEmptyLine: String {
        switch filter {
        case .all: "No apps found"
        case .running: "No apps are running"
        case .outdated: updates.hasLoaded ? "Every app is up to date" : "Checking for updates…"
        case .homebrew: "No apps were installed with Homebrew"
        case .external: "No apps on other disks"
        case .unused: "Every app was opened in the last 6 months"
        case .intel: "No apps run only on Intel"
        }
    }

    /// The chosen apps the app may remove: never one left to its maker's own uninstaller.
    public var selectedApps: [InstalledApp] { apps.filter { selected.contains($0.id) && !$0.vendorOnly } }
    public var selectedBytes: Int64 {
        selectedApps.reduce(0) { $0 + uninstallBytes($1) }
    }
    public var selectedDataBytes: Int64 {
        selectedApps.reduce(0) { total, app in total + chosenLeftovers(of: app).reduce(0) { $0 + $1.bytes } }
    }

    /// The leftovers that go with an app when it is uninstalled. None when another copy shares its bundle id.
    public func chosenLeftovers(of app: InstalledApp) -> [Leftover] {
        app.sharesBundleID ? [] : app.leftovers.filter { !excludedLeftovers.contains($0.id) }
    }

    public func isChosen(_ leftover: Leftover) -> Bool { !excludedLeftovers.contains(leftover.id) }

    public func toggle(_ leftover: Leftover) {
        if excludedLeftovers.contains(leftover.id) { excludedLeftovers.remove(leftover.id) } else { excludedLeftovers.insert(leftover.id) }
    }
    /// What uninstalling every app would free, as the rows add up.
    public var totalBytes: Int64 { apps.reduce(0) { $0 + uninstallBytes($1) } }

    /// What uninstalling the app frees: the app and the files chosen to go with it. Rows, sorting and the footer all use it.
    public func uninstallBytes(_ app: InstalledApp) -> Int64 {
        app.appBytes + chosenLeftovers(of: app).reduce(0) { $0 + $1.bytes }
    }

    /// Stops finding apps. The list goes back to how it was before; nothing found since is shown.
    public func stop() {
        loadGeneration += 1
        loadStop?.stop()
        isLoading = false
        foundSoFar = []
    }

    public func load() async {
        loadGeneration += 1
        let mine = loadGeneration
        let stop = StopSignal()
        loadStop = stop
        isLoading = true
        let inventory = inventory
        let makeState = makeState
        let startup = startup
        foundSoFar = []
        expectedCount = await Task.detached { inventory.appCount }.value
        let (stream, found) = AsyncStream.makeStream(of: InstalledApp.self)
        let listing = Task { for await app in stream where mine == loadGeneration { foundSoFar.append(app) } }
        // Reading the live state runs lsof, so it happens off the main thread too.
        let (apps, items) = await Task.detached {
            let apps = inventory.scan(state: makeState(), stop: stop) { found.yield($0) }
            found.finish()
            return (apps, (startup.list(), startup.loginItems()))
        }.value
        await listing.value
        guard mine == loadGeneration else { return }
        foundSoFar = []
        self.apps = apps
        intelOnly = Set(apps.filter { MachO.isIntelOnly(app: $0.url) }.map(\.id))
        self.startupItems = items.0
        loginItems = items.1
        selected = selected.intersection(apps.map(\.id))
        selectedStartup = selectedStartup.intersection(items.0.map(\.id))
        excludedLeftovers = Set(apps.flatMap(\.leftovers).filter(\.checkFirst).map(\.id))
        isLoading = false
        hasLoaded = true
        await trashed.refresh()
    }

    /// Quits the selected apps that are running, waiting up to ten seconds for each. Returns the names still running.
    /// With `force`, they close at once without asking to save, for an app that did not quit when asked.
    public func quitSelected(force: Bool = false) async -> [String] {
        let ids = Set(selectedApps.filter(\.isRunning).map(\.bundleID))
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map(ids.contains) ?? false }
        for app in running { _ = force ? app.forceTerminate() : app.terminate() }
        for _ in 0..<40 where running.contains(where: { !$0.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return running.filter { !$0.isTerminated }.compactMap(\.localizedName)
    }

    /// Moves the selected apps and their chosen leftovers to the Trash, and keeps a summary for the screen after.
    public func uninstallSelected() async {
        let chosen = selectedApps.map { ($0, chosenLeftovers(of: $0)) }
        let outcomes = await run { inventory, state in
            chosen.map { app, leftovers in inventory.uninstall(app, leftovers: leftovers.map(\.url), state: state) }
        }
        let apps = zip(chosen, outcomes).compactMap { pair, outcome -> UninstallSummary.App? in
            let (app, leftovers) = pair
            guard let trashURL = outcome.appTrashURL else { return nil }
            let failed = Set(outcome.failed.map(\.path))
            let files = leftovers.filter { !failed.contains($0.url.standardizedFileURL.path) }
            return .init(name: app.name, bytes: app.appBytes + files.reduce(0) { $0 + $1.bytes }, files: files.count, trashURL: trashURL)
        }
        let total = combined(outcomes)
        // Apps Homebrew installed: its record goes too, so it stops offering updates for them.
        let gone = zip(chosen, outcomes).filter { $0.1.appTrashURL != nil }.map(\.0.0.url)
        let source = tools.source
        await Task.detached { for app in gone { source.forgetCask(ofApp: app) } }.value
        lastOutcome = total
        if !apps.isEmpty {
            lastUninstall = UninstallSummary(
                apps: apps.sorted { $0.bytes > $1.bytes }, trashURLs: total.trashURLs, failed: total.failed,
                alreadyGone: total.alreadyGone.count, reappeared: total.reappeared)
        }
        selected = []
        await load()
    }

    /// Moves the chosen leftovers of the selected apps to the Trash and keeps the apps.
    public func clearDataSelected() async {
        let chosen = selectedApps.map { ($0, chosenLeftovers(of: $0).map(\.url)) }
        let outcomes = await run { inventory, state in
            chosen.map { app, leftovers in inventory.clearData(of: app, leftovers: leftovers, state: state) }
        }
        lastOutcome = combined(outcomes)
        await load()
    }

    /// Deletes what an uninstall moved to the Trash, holding the operation lock. Returns why it could not, or nil.
    public func deleteFromTrash(_ paths: [String]) async -> String? {
        let lock = inventory.lock
        let result = await Task.detached {
            lock.run("Apps") { paths.filter { (try? FileManager.default.removeItem(atPath: $0)) == nil }.count }
        }.value
        switch result {
        case .busy(let holder): return "Can't delete them now: another cleanup is running (\(holder))"
        case .done(let failed): return failed == 0 ? nil : "\(failed) could not be deleted"
        }
    }

    public func remove(_ item: StartupItem) async -> String? {
        do {
            try startup.remove(item)
        } catch {
            return error.localizedDescription
        }
        startupItems.removeAll { $0.id == item.id }
        selectedStartup.remove(item.id)
        return nil
    }

    /// The login items whose name or maker contains the search.
    public var visibleLoginItems: [BackgroundItems.LoginItem] {
        let query = startupSearch.lowercased()
        guard !query.isEmpty else { return loginItems }
        return loginItems.filter { $0.name.lowercased().contains(query) || $0.developer?.lowercased().contains(query) == true }
    }

    /// Turns a startup item off or back on, then reads its state again. Returns why it could not.
    public func setEnabled(_ item: StartupItem, _ on: Bool) async -> String? {
        let startup = startup
        let problem: String? = await Task.detached {
            do {
                try startup.setEnabled(item, on)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        let fresh = await Task.detached { startup.list() }.value
        startupItems = fresh
        return problem
    }

    /// Removes every selected startup item. Returns why the first one that could not be removed stayed.
    /// Items for everyone on this Mac go together, so macOS asks for the password once.
    public func removeSelectedStartup() async -> String? {
        var problem: String?
        let chosen = startupItems.filter { selectedStartup.contains($0.id) }
        for item in chosen where !item.forEveryone {
            if let reason = await remove(item), problem == nil { problem = reason }
        }
        let shared = chosen.filter(\.forEveryone)
        guard !shared.isEmpty else { return problem }
        do {
            try startup.removeForEveryone(shared)
            let ids = Set(shared.map(\.id))
            startupItems.removeAll { ids.contains($0.id) }
            selectedStartup.subtract(ids)
        } catch {
            problem = problem ?? error.localizedDescription
        }
        return problem
    }

    /// Runs removals off the main thread with one live state, marking the model busy meanwhile.
    private func run(_ work: @escaping @Sendable (AppInventory, any SystemState) -> [UninstallOutcome]) async -> [UninstallOutcome] {
        isRemoving = true
        let inventory = inventory
        let makeState = makeState
        let outcomes = await Task.detached { work(inventory, makeState()) }.value
        isRemoving = false
        return outcomes
    }

    private func combined(_ outcomes: [UninstallOutcome]) -> UninstallOutcome {
        outcomes.reduce(into: UninstallOutcome()) { total, one in
            total.removed += one.removed
            total.trashURLs += one.trashURLs
            total.failed += one.failed
            total.alreadyGone += one.alreadyGone
            total.reappeared += one.reappeared
        }
    }
}
