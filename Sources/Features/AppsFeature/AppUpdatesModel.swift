public import AppInventory
import AppKit
public import Foundation
public import Observation

/// Updates for installed apps, read when the Updates section is first opened. Homebrew ones update from here; apps with
/// their own updater open so it can run.
@MainActor @Observable
public final class AppUpdatesModel {
    public private(set) var updates: [AppUpdate] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    /// The last check was stopped before it finished.
    public private(set) var stopped = false
    private var generation = 0
    private var work: Task<[AppUpdate], Never>?
    public private(set) var isUpdating = false
    public var selected: Set<String> = []
    public var search = ""

    private let source: AppUpdates
    private let defaults: UserDefaults
    private let running: @Sendable () -> Set<String>
    static let skippedKey = "skippedAppVersions"

    @Sendable nonisolated public static func runningApps() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    public init(
        source: AppUpdates = .standard(),
        defaults: UserDefaults = .standard,
        running: @escaping @Sendable () -> Set<String> = AppUpdatesModel.runningApps
    ) {
        self.source = source
        self.defaults = defaults
        self.running = running
    }

    public var visible: [AppUpdate] {
        let query = search.lowercased()
        return query.isEmpty ? updates : updates.filter { $0.name.lowercased().contains(query) }
    }

    public var selectedUpdates: [AppUpdate] { updates.filter { selected.contains($0.id) } }

    private var skipped: [String: String] { defaults.dictionary(forKey: Self.skippedKey) as? [String: String] ?? [:] }

    public func load() async {
        generation += 1
        let mine = generation
        isLoading = true
        stopped = false
        let source = source
        let work = Task.detached { await source.list() }
        self.work = work
        let found = await work.value
        guard mine == generation else { return }
        let skipped = skipped
        updates = found.filter { skipped[$0.id] != $0.latest }
        selected = Set(updates.filter { if case .homebrew = $0.source { true } else { false } }.map(\.id))
        isLoading = false
        hasLoaded = true
    }

    /// Stops the check: the feeds being read are cancelled, and nothing it found is shown.
    public func stop() {
        generation += 1
        work?.cancel()
        isLoading = false
        stopped = true
    }

    /// Hides this version; a later one shows again.
    public func skip(_ update: AppUpdate) {
        var all = skipped
        all[update.id] = update.latest
        defaults.set(all, forKey: Self.skippedKey)
        updates.removeAll { $0.id == update.id }
        selected.remove(update.id)
    }

    public func canSelect(_ update: AppUpdate) -> Bool { if case .homebrew = update.source { true } else { false } }

    public func toggle(_ update: AppUpdate) {
        guard canSelect(update) else { return }
        if selected.contains(update.id) { selected.remove(update.id) } else { selected.insert(update.id) }
    }

    /// Updates each ticked app with Homebrew, one after another, then reads updates again. Returns the first problem.
    public func updateSelected() async -> String? {
        isUpdating = true
        let chosen = selectedUpdates
        let source = source
        let running = running()
        let problems = await Task.detached { chosen.compactMap { source.upgrade($0, running: running) } }.value
        await load()
        isUpdating = false
        return problems.first
    }
}
