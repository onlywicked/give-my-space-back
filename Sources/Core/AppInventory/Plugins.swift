import Foundation
import Platform

/// Plug-ins an app installs outside its bundle: audio plug-ins and drivers, settings panes, input methods, screen savers,
/// Quick Look previews. Nothing ties them to the app by name, so they are matched by the developer team that signed both.
extension AppInventory {
    /// Plug-ins signed by the app's own team, always to check first: a signature says who made a plug-in, not which app
    /// put it there. None when another installed app has the same team, since that app may be the one using it.
    func plugInLeftovers(app bundle: URL) -> [Leftover] {
        guard let team = teams.team(of: bundle) else { return [] }
        let homeSafety = PathSafety(home: home)
        let systemSafety = systemRoot.map { PathSafety(home: home, systemRoot: $0) }
        var places: [(folder: URL, system: Bool)] = locations.plugIns.map {
            (home.appendingPathComponent("Library/" + $0, isDirectory: true), false)
        }
        if let systemRoot {
            places += locations.plugIns.map { (systemRoot.appendingPathComponent("Library/" + $0, isDirectory: true), true) }
        }
        let found = places.flatMap { place -> [Leftover] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: place.folder.path)) ?? []
            return names.filter { !$0.hasPrefix(".") }.sorted().compactMap { name in
                let url = place.folder.appendingPathComponent(name)
                let allowed = place.system ? systemSafety?.checkAppLeftover(url) == .ok : homeSafety.check(url) == .ok
                guard allowed, teams.team(of: url) == team else { return nil }
                return Leftover(
                    url: url, bytes: Sizer.allocatedBytes(of: url), checkFirst: true, match: .sameMaker, needsPassword: place.system)
            }
        }
        // Read other apps' teams only when there is something to give: most apps have no plug-ins.
        guard !found.isEmpty else { return [] }
        let others = applicationFolders.flatMap(Self.appBundles).filter { $0.standardizedFileURL != bundle.standardizedFileURL }
        return others.contains { teams.team(of: $0) == team } ? [] : found
    }
}

/// Signing teams by bundle path, read once per bundle as long as it does not change: every app is compared with every
/// other app's team.
final class TeamCache: @unchecked Sendable {
    private let read: @Sendable (URL) -> String?
    private let lock = NSLock()
    private var known: [String: (stamp: Date?, team: String?)] = [:]

    init(read: @escaping @Sendable (URL) -> String?) { self.read = read }

    func team(of url: URL) -> String? {
        let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let hit = lock.withLock({ known[url.path] }), hit.stamp == stamp { return hit.team }
        let team = read(url)
        lock.withLock { known[url.path] = (stamp, team) }
        return team
    }
}
