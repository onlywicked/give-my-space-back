public import Foundation
public import Platform

/// An app someone dragged to the Trash, whose data is still on the Mac.
public struct TrashedApp: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let leftovers: [Leftover]

    public var bytes: Int64 { leftovers.reduce(0) { $0 + $1.bytes } }
}

extension AppInventory {
    public var trashFolder: URL { home.appendingPathComponent(".Trash", isDirectory: true) }

    /// Apps at the top of the Trash with leftovers, matched the same way as for uninstall. An app another copy of which is
    /// still installed is left out: the data is that copy's.
    public func trashedApps(state: any SystemState) -> [TrashedApp] {
        guard !access.needsPermission(trashFolder) else { return [] }
        let installed = Set(applicationFolders.flatMap(Self.appBundles).compactMap(Self.bundleID(of:)))
        return Self.appBundles(in: trashFolder).compactMap { bundle -> TrashedApp? in
            guard let id = Self.bundleID(of: bundle), !installed.contains(id), !id.lowercased().hasPrefix("com.apple.") else { return nil }
            let name = bundle.deletingPathExtension().lastPathComponent
            let found = leftovers(bundleID: id, name: displayName(of: bundle) ?? name)
            return found.isEmpty ? nil : TrashedApp(url: bundle, name: name, bundleID: id, leftovers: found)
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// Moves the chosen leftovers of an app still in the Trash to the Trash too, matched again first. Refused while the app
    /// runs, once it is back out of the Trash, or once another copy is installed.
    public func removeLeftovers(of app: TrashedApp, leftovers chosen: [URL], state: any SystemState) -> UninstallOutcome {
        switch lock.run("Apps", { removeLeftoversHoldingLock(of: app, leftovers: chosen, state: state) }) {
        case .done(let outcome): return outcome
        case .busy(let holder):
            return UninstallOutcome(failed: [.init(path: app.url.path, reason: "another cleanup is running (\(holder))")])
        }
    }

    private func removeLeftoversHoldingLock(of app: TrashedApp, leftovers chosen: [URL], state: any SystemState) -> UninstallOutcome {
        var outcome = UninstallOutcome()
        guard trashedApps(state: state).contains(where: { $0.url == app.url && $0.bundleID == app.bundleID }) else {
            outcome.failed.append(.init(path: app.url.path, reason: "\(app.name) is not in the Trash any more"))
            return outcome
        }
        guard !state.runningBundleIDs().contains(app.bundleID) else {
            outcome.failed.append(.init(path: app.url.path, reason: "\(app.name) is running; quit it first"))
            return outcome
        }
        let current = leftovers(bundleID: app.bundleID, name: displayName(of: app.url) ?? app.name)
        let allowed = Dictionary(current.map { ($0.url.standardizedFileURL.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        var asRoot: [URL] = []
        for url in chosen.map(\.standardizedFileURL) {
            guard allowed[url.path] != nil else {
                outcome.failed.append(.init(path: url.path, reason: "not a leftover of \(app.name)"))
                continue
            }
            if !isInHome(url) {
                asRoot.append(url)
                continue
            }
            do {
                try remove(url, into: &outcome)
            } catch {
                outcome.failed.append(.init(path: url.path, reason: error.localizedDescription))
            }
        }
        if !asRoot.isEmpty { removeAsRoot(asRoot, app: app.url, into: &outcome) }
        OperationsLog(home: home).append(
            outcome.removed.map { .init(area: "Apps", action: "trashed", bytes: allowed[$0] ?? 0, path: $0) })
        return outcome
    }

    static func bundleID(of bundle: URL) -> String? {
        (NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) as? [String: Any])?["CFBundleIdentifier"] as? String
    }

    func displayName(of bundle: URL) -> String? {
        let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        return (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
    }
}
