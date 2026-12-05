public import Foundation
public import Platform

extension AppInventory {
    /// Removes the app and its leftovers, after checking it is a top-level app in an Applications folder and not running.
    /// `chosenLeftovers` are the leftovers the person kept selected; anything not matched for this app is refused.
    /// Everything goes to the Trash, so an uninstall can always be put back.
    public func uninstall(_ app: InstalledApp, leftovers chosenLeftovers: [URL], state: any SystemState)
        -> UninstallOutcome
    {
        removeHoldingLock(app, leftovers: chosenLeftovers, removingApp: true, state: state)
    }

    /// Removes only the chosen leftovers and keeps the app, so it starts fresh next time, with the same checks as uninstall.
    public func clearData(of app: InstalledApp, leftovers chosenLeftovers: [URL], state: any SystemState) -> UninstallOutcome {
        removeHoldingLock(app, leftovers: chosenLeftovers, removingApp: false, state: state)
    }

    private func removeHoldingLock(_ app: InstalledApp, leftovers chosenLeftovers: [URL], removingApp: Bool, state: any SystemState)
        -> UninstallOutcome
    {
        let removal = { remove(app, leftovers: chosenLeftovers, removingApp: removingApp, state: state) }
        switch lock.run("Apps", removal) {
        case .done(let outcome):
            return outcome
        case .busy(let holder):
            return UninstallOutcome(failed: [.init(path: app.url.path, reason: "another cleanup is running (\(holder))")])
        }
    }

    private func remove(_ app: InstalledApp, leftovers chosenLeftovers: [URL], removingApp: Bool, state: any SystemState)
        -> UninstallOutcome
    {
        var outcome = UninstallOutcome()
        let bundle = app.url.standardizedFileURL
        guard bundle.pathExtension == "app", isListedLocation(bundle) else {
            outcome.failed.append(.init(path: bundle.path, reason: "not an app in an Applications folder"))
            return outcome
        }
        guard !bundle.path.hasPrefix("/System/") else {
            outcome.failed.append(.init(path: bundle.path, reason: "part of macOS"))
            return outcome
        }
        guard !app.vendorOnly, !locations.needsVendorUninstaller(bundleID: app.bundleID, name: app.name) else {
            outcome.failed.append(.init(path: bundle.path, reason: "Use its maker’s own uninstaller"))
            return outcome
        }
        guard !state.runningBundleIDs().contains(app.bundleID) else {
            outcome.failed.append(.init(path: bundle.path, reason: "\(app.name) is running; quit it first"))
            return outcome
        }
        // Leftovers are matched again now, so a stale or forged list can never point anywhere else.
        let current = describe(bundle, running: [])
        // An app updated or replaced since the scan is not the one the person chose: they look again first.
        guard let current, current.bundleID == app.bundleID, current.version == app.version else {
            outcome.failed.append(.init(path: bundle.path, reason: "Updated since the scan, scan again"))
            return outcome
        }
        let allowed = Set(current.leftovers.map(\.url.standardizedFileURL.path))
        let shared = !otherCopies(of: app.bundleID, except: bundle).isEmpty
        var targets = sort(chosenLeftovers, allowed: allowed, shared: shared, app: app, into: &outcome)
        // Anything only an administrator can move goes in one root step at the end, so macOS asks once.
        var asRoot = targets.filter { !isInHome($0) }
        targets.removeAll { !isInHome($0) }
        if removingApp {
            do {
                try remove(bundle, into: &outcome)
                outcome.appTrashURL = outcome.trashURLs.last
            } catch {
                asRoot.insert(bundle, at: 0)
            }
        }
        for target in targets {
            do {
                try remove(target, into: &outcome)
            } catch {
                outcome.failed.append(.init(path: target.path, reason: error.localizedDescription))
            }
        }
        if !asRoot.isEmpty { removeAsRoot(asRoot, app: bundle, into: &outcome) }
        outcome.reappeared = outcome.removed.filter { FileManager.default.fileExists(atPath: $0) }
        var sizes = Dictionary(
            current.leftovers.map { ($0.url.standardizedFileURL.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        sizes[bundle.path] = app.appBytes
        OperationsLog(home: home).append(
            outcome.removed.map {
                .init(area: "Apps", action: "trashed", bytes: sizes[URL(fileURLWithPath: $0).standardizedFileURL.path] ?? 0, path: $0)
            })
        return outcome
    }

    /// The chosen leftovers that may go: matched for this app just now and not shared with another copy of it. The rest
    /// are noted as already gone or refused.
    private func sort(_ chosen: [URL], allowed: Set<String>, shared: Bool, app: InstalledApp, into outcome: inout UninstallOutcome) -> [URL]
    {
        var targets: [URL] = []
        for url in chosen.map(\.standardizedFileURL) {
            if !allowed.contains(url.path) && !FileManager.default.fileExists(atPath: url.path) {
                outcome.alreadyGone.append(url)
            } else if !allowed.contains(url.path) {
                outcome.failed.append(.init(path: url.path, reason: "not a leftover of \(app.name)"))
            } else if shared {
                outcome.failed.append(.init(path: url.path, reason: "kept: another copy of \(app.name) uses it"))
            } else {
                targets.append(url)
            }
        }
        return targets
    }

    func remove(_ url: URL, into outcome: inout UninstallOutcome) throws {
        outcome.trashURLs.append(try trash.move(url).path)
        outcome.removed.append(url.path)
    }
}
