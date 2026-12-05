public import AppInventory
public import Foundation
public import Observation
public import Platform

/// Apps someone dragged to the Trash that left data behind, offered for removal in a sheet. Each app can be muted.
@MainActor @Observable
public final class TrashedAppsModel {
    /// Apps in the Trash with leftovers, muted ones left out, largest first.
    public private(set) var apps: [TrashedApp] = []
    public var showsSheet = false
    public private(set) var isRemoving = false
    /// What could not be moved in the last removal.
    public private(set) var lastFailures: [UninstallOutcome.Failure] = []
    /// Leftovers ticked for removal. Check-first ones start unticked.
    public private(set) var chosen: Set<String> = []

    private let inventory: AppInventory
    private let defaults: UserDefaults
    private let makeState: @Sendable () -> any SystemState
    /// Clears Homebrew's record of an app that was at this place, when Homebrew installed it there.
    private let forgetHomebrewRecord: @Sendable (URL) -> Void
    /// Apps already listed once, so a refresh can say which are new.
    private var seen: Set<String> = []
    static let mutedKey = "mutedTrashedApps"

    public init(
        inventory: AppInventory = .standard(),
        defaults: UserDefaults = .standard,
        state: @escaping @Sendable () -> any SystemState = { LiveSystemState() },
        forgetHomebrewRecord: @escaping @Sendable (URL) -> Void = { _ in }
    ) {
        self.forgetHomebrewRecord = forgetHomebrewRecord
        self.inventory = inventory
        self.defaults = defaults
        self.makeState = state
    }

    /// Bundle ids the person asked never to be asked about again.
    public var muted: Set<String> { Set(defaults.stringArray(forKey: Self.mutedKey) ?? []) }

    public var bytes: Int64 { apps.reduce(0) { $0 + $1.bytes } }
    public var chosenLeftovers: [Leftover] { apps.flatMap(\.leftovers).filter { chosen.contains($0.id) } }
    public var chosenCount: Int { chosenLeftovers.count }
    public var chosenBytes: Int64 { chosenLeftovers.reduce(0) { $0 + $1.bytes } }

    /// Reads the Trash again. Returns the apps listed for the first time.
    @discardableResult
    public func refresh() async -> [TrashedApp] {
        let inventory = inventory
        let makeState = makeState
        let found = await Task.detached { inventory.trashedApps(state: makeState()) }.value
        let muted = muted
        apps = found.filter { !muted.contains($0.bundleID) }
        let fresh = apps.filter { !seen.contains($0.id) }
        seen.formUnion(fresh.map(\.id))
        let known = Set(apps.flatMap(\.leftovers).map(\.id))
        chosen = chosen.intersection(known).union(fresh.flatMap(\.leftovers).filter { !$0.checkFirst }.map(\.id))
        return fresh
    }

    public func isChosen(_ leftover: Leftover) -> Bool { chosen.contains(leftover.id) }

    public func toggle(_ leftover: Leftover) {
        if chosen.contains(leftover.id) { chosen.remove(leftover.id) } else { chosen.insert(leftover.id) }
    }

    public func mute(_ app: TrashedApp) { mute(bundleID: app.bundleID) }

    public func mute(bundleID: String) {
        defaults.set(Array(muted.union([bundleID])).sorted(), forKey: Self.mutedKey)
        let gone = apps.filter { $0.bundleID == bundleID }
        apps.removeAll { $0.bundleID == bundleID }
        chosen.subtract(gone.flatMap(\.leftovers).map(\.id))
    }

    /// Moves the ticked leftovers of each app to the Trash, then reads the Trash again.
    public func removeChosen() async {
        isRemoving = true
        let work = apps.map { app in (app, app.leftovers.filter { chosen.contains($0.id) }.map(\.url)) }.filter { !$0.1.isEmpty }
        let inventory = inventory
        let makeState = makeState
        let outcomes = await Task.detached {
            let state = makeState()
            return work.map { inventory.removeLeftovers(of: $0.0, leftovers: $0.1, state: state) }
        }.value
        lastFailures = outcomes.flatMap(\.failed)
        // An app Homebrew installed in /Applications is now in the Trash: Homebrew stops listing and updating it, and
        // it can be installed again. Homebrew acts only when the app is no longer there.
        let forget = forgetHomebrewRecord
        let places = work.map { URL(fileURLWithPath: "/Applications").appendingPathComponent($0.0.url.lastPathComponent) }
        await Task.detached { places.forEach(forget) }.value
        chosen = []
        await refresh()
        isRemoving = false
    }
}
