import Foundation
import Platform

/// The app groups each app declares in its signed entitlements: the group containers it may use. Read once per bundle,
/// and again only when the bundle changes.
final class GroupCache: @unchecked Sendable {
    private let read: @Sendable (URL) -> [String]
    private let lock = NSLock()
    private var known: [String: (stamp: Date?, groups: [String])] = [:]

    private var everyone: (bundles: [String], at: Date, groups: [String: [String]])?

    init(read: @escaping @Sendable (URL) -> [String]) { self.read = read }

    /// Every bundle's groups by path, worked out once for a scan: the same list asked again within ten seconds is not
    /// read again.
    func groups(ofAll bundles: [URL]) -> [String: [String]] {
        let paths = bundles.map(\.standardizedFileURL.path).sorted()
        if let cached = lock.withLock({ everyone }), cached.bundles == paths, Date().timeIntervalSince(cached.at) < 10 {
            return cached.groups
        }
        let groups = Dictionary(paths.map { ($0, self.groups(of: URL(fileURLWithPath: $0))) }, uniquingKeysWith: { first, _ in first })
        lock.withLock { everyone = (paths, Date(), groups) }
        return groups
    }

    func groups(of url: URL) -> [String] {
        let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let hit = lock.withLock({ known[url.path] }), hit.stamp == stamp { return hit.groups }
        let groups = read(url)
        lock.withLock { known[url.path] = (stamp, groups) }
        return groups
    }
}

extension AppInventory {
    /// Adds the group containers the app declares, as check-first, and drops any group container another installed app
    /// declares too: that app may be using it.
    func withDeclaredGroups(_ leftovers: [Leftover], app bundle: URL) -> [Leftover] {
        let all = groups.groups(ofAll: applicationFolders.flatMap(Self.appBundles))
        let mine = bundle.standardizedFileURL.path
        let others = Set(all.filter { $0.key != mine }.values.joined())
        let folder = home.appendingPathComponent("Library/Group Containers", isDirectory: true)
        let safety = PathSafety(home: home)
        var found = leftovers.filter { $0.match != .groupContainer || !others.contains($0.url.lastPathComponent) }
        let have = Set(found.map(\.url.lastPathComponent))
        for group in groups.groups(of: bundle) where !others.contains(group) && !have.contains(group) {
            let url = folder.appendingPathComponent(group)
            guard !group.contains("/"), !access.needsPermission(url), FileManager.default.fileExists(atPath: url.path),
                safety.check(url) == .ok
            else { continue }
            found.append(
                Leftover(
                    url: url, bytes: Sizer.allocatedBytes(of: url, skipping: access), checkFirst: true, match: .groupContainer,
                    kind: "Shared with the maker’s other apps"))
        }
        return found
    }
}
