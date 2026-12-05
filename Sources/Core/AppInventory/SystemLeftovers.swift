import Foundation
import Platform

/// What apps leave for everyone on this Mac: launch jobs, privileged helpers, and their system Library folders.
extension AppInventory {
    /// Matched by exact bundle id, and by app name as check-first. Never for macOS's own apps, and only directly inside the
    /// system Library folders an app may use.
    func systemLeftovers(bundleID: String, name: String) -> [Leftover] {
        guard let systemRoot, !bundleID.lowercased().hasPrefix("com.apple.") else { return [] }
        let safety = PathSafety(home: home, systemRoot: systemRoot)
        let library = systemRoot.appendingPathComponent("Library", isDirectory: true)
        var seen = Set<String>()
        return locations.system.flatMap { place -> [Leftover] in
            if place.byName && !Self.isUsableName(name) { return [] }
            return place.items(in: library, id: bundleID, name: name).compactMap { url in
                guard safety.checkAppLeftover(url) == .ok, seen.insert(url.path.lowercased()).inserted else { return nil }
                return Leftover(
                    url: url, bytes: Sizer.allocatedBytes(of: url, skipping: access), checkFirst: place.review || place.byName,
                    match: place.byName ? .name : .bundleID, needsPassword: true, kind: place.kind)
            }
        }
    }

    func isInHome(_ url: URL) -> Bool {
        let base = home.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        return parts.count > base.count && Array(parts.prefix(base.count)) == base
    }

    /// Moves system leftovers, and an app only an administrator can move, to the person's Trash with one password prompt.
    /// Each is checked again first: an allowed place, not a symlink, and the same file as now.
    func removeAsRoot(_ urls: [URL], app: URL, into outcome: inout UninstallOutcome) {
        let safety = systemRoot.map { PathSafety(home: home, systemRoot: $0) }
        var items: [RootRemoval.Item] = []
        // Ids are numbers: the script's output is read word by word, and a path can hold spaces.
        for url in Self.withReceiptFiles(urls) {
            let isApp = url == app
            guard isApp || safety?.checkAppLeftover(url) == .ok, let identity = FileIdentity(of: url) else {
                outcome.failed.append(.init(path: url.path, reason: "not a place uninstall may change"))
                continue
            }
            items.append(RootRemoval.Item(id: String(items.count), path: url.path, identity: identity, toTrash: true))
        }
        guard !items.isEmpty else { return }
        let output = adminShell.run(RootRemoval.commands(for: items))
        let results = RootRemoval.results(output: output)
        for item in items {
            if case .removed(let trashed) = results[item.id] {
                outcome.removed.append(item.path)
                if let trashed { outcome.trashURLs.append(trashed) }
                if item.path == app.path { outcome.appTrashURL = trashed }
            } else {
                let reason =
                    switch results[item.id] {
                    case _ where output == nil: "the password was not given"
                    case .changed: "changed; look again"
                    case .refused: "not a place uninstall may change"
                    default: "could not move"
                    }
                outcome.failed.append(.init(path: item.path, reason: reason))
            }
        }
    }
}
