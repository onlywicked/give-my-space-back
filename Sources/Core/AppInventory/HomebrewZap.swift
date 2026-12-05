import Foundation
import Platform

/// What Homebrew lists for each cask to remove with `brew uninstall --zap`: the files its app leaves behind. Read with
/// one `brew info` for every installed cask, kept for ten minutes.
final class ZapIndex: @unchecked Sendable {
    private let read: @Sendable () -> String?
    private let lock = NSLock()
    /// Held while Homebrew is asked, so a scan's parallel readers wait for one answer instead of each asking.
    private let asking = NSLock()
    private var cached: (at: Date, byApp: [String: [String]])?
    private var names: (bundles: [String], at: Date, byPath: [String: [String]])?

    /// Each app's name and bundle id, lowercased, worked out once for a scan.
    func identities(of bundles: [URL]) -> [String: [String]] {
        let paths = bundles.map(\.standardizedFileURL.path).sorted()
        if let names = lock.withLock({ names }), names.bundles == paths, Date().timeIntervalSince(names.at) < 10 { return names.byPath }
        let byPath = Dictionary(
            paths.map { path -> (String, [String]) in
                let url = URL(fileURLWithPath: path)
                return (
                    path, [url.deletingPathExtension().lastPathComponent.lowercased(), (AppInventory.bundleID(of: url) ?? "").lowercased()]
                )
            }, uniquingKeysWith: { first, _ in first })
        lock.withLock { names = (paths, Date(), byPath) }
        return byPath
    }

    init(read: @escaping @Sendable () -> String?) { self.read = read }

    /// The zap paths by app bundle name, like `Ghostty.app`.
    func paths(forApp name: String) -> [String] {
        asking.lock()
        defer { asking.unlock() }
        if let cached = lock.withLock({ cached }), Date().timeIntervalSince(cached.at) < 600 { return cached.byApp[name] ?? [] }
        let byApp = read().map(Self.parse) ?? [:]
        lock.withLock { cached = (Date(), byApp) }
        return byApp[name] ?? []
    }

    /// Whether an installed cask put the app with this bundle name, like `IINA.app`.
    func installs(app name: String) -> Bool {
        asking.lock()
        defer { asking.unlock() }
        if let cached = lock.withLock({ cached }), Date().timeIntervalSince(cached.at) < 600 { return cached.byApp[name] != nil }
        let byApp = read().map(Self.parse) ?? [:]
        lock.withLock { cached = (Date(), byApp) }
        return byApp[name] != nil
    }

    /// `brew info --cask --json=v2 --installed`: each cask's app names and the `trash` and `delete` paths of its zap.
    /// Every cask's app is listed, with no paths when its cask has no zap.
    static func parse(_ json: String) -> [String: [String]] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let casks = object["casks"] as? [[String: Any]]
        else { return [:] }
        var byApp: [String: [String]] = [:]
        for cask in casks {
            let artifacts = cask["artifacts"] as? [[String: Any]] ?? []
            let apps = artifacts.compactMap { $0["app"] as? [Any] }.flatMap { $0 }.compactMap { $0 as? String }
            let zaps = artifacts.compactMap { $0["zap"] as? [[String: Any]] }.flatMap { $0 }
            let paths = zaps.flatMap { zap in
                ["trash", "delete"].flatMap { key -> [String] in
                    if let one = zap[key] as? String { return [one] }
                    return zap[key] as? [String] ?? []
                }
            }
            for app in apps { byApp[app, default: []] += paths }
        }
        return byApp
    }

    static func live() -> String? {
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let brew else { return nil }
        let environment = ProcessInfo.processInfo.environment.merging(["HOMEBREW_NO_AUTO_UPDATE": "1"]) { $1 }
        guard let result = ProcessRunner.run(brew, ["info", "--cask", "--json=v2", "--installed"], environment: environment, timeout: 60),
            result.status == 0
        else { return nil }
        return result.output
    }
}

extension AppInventory {
    /// The files Homebrew lists for the app's cask that exist now, as check-first: a cask can list a folder other tools
    /// share, like `~/.android`.
    func zapLeftovers(app bundle: URL, besides found: [Leftover]) -> [Leftover] {
        let patterns = zaps.paths(forApp: bundle.lastPathComponent)
        guard !patterns.isEmpty else { return [] }
        return listed(patterns, match: .homebrew, kind: "Listed by Homebrew for this app", besides: found, others: otherApps(than: bundle))
    }

    /// The places the leftovers file names for this app's bundle id, as check-first.
    func appSpecificLeftovers(bundleID: String, besides found: [Leftover], others: Set<String>) -> [Leftover] {
        locations.apps.filter { $0.ids.contains(bundleID) }.flatMap { entry in
            listed(entry.paths, match: .knownPlace, kind: entry.kind, besides: found, others: others)
        }
    }

    /// Native messaging hosts whose program is inside the app: the bridge between a browser extension and the app.
    func browserBridges(app bundle: URL) -> [Leftover] {
        let appPath = bundle.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let safety = PathSafety(home: home)
        return locations.nativeMessaging.flatMap { folder -> [Leftover] in
            let hosts = support.appendingPathComponent(folder, isDirectory: true)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: hosts.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
            return names.compactMap { name in
                let manifest = hosts.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: manifest),
                    let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let program = object["path"] as? String,
                    URL(fileURLWithPath: program).standardizedFileURL.path.hasPrefix(appPath),
                    safety.check(manifest) == .ok
                else { return nil }
                return Leftover(
                    url: manifest, bytes: Sizer.allocatedBytes(of: manifest), checkFirst: false, match: .browserBridge,
                    kind: "Lets a browser extension talk to the app")
            }
        }
    }

    /// Every other installed app's name and bundle id, lowercased: a listed place named for one of them is theirs, like
    /// ChatGPT's cask listing Codex's data.
    func otherApps(than bundle: URL) -> Set<String> {
        let mine = bundle.standardizedFileURL.path
        return Set(zaps.identities(of: applicationFolders.flatMap(Self.appBundles)).filter { $0.key != mine }.values.joined())
    }

    /// The existing items `patterns` name: places in the home folder, or system places an uninstall may change, never
    /// through `..`, never one already found, and never one with another app's name in it.
    func listed(_ patterns: [String], match: Leftover.Match, kind: String, besides found: [Leftover], others: Set<String>) -> [Leftover] {
        let homeSafety = PathSafety(home: home)
        let systemSafety = systemRoot.map { PathSafety(home: home, systemRoot: $0) }
        var seen = Set(found.map { $0.url.standardizedFileURL.path.lowercased() })
        return patterns.flatMap { pattern -> [Leftover] in
            guard !pattern.split(separator: "/").contains(".."), pattern.hasPrefix("~/") || pattern.hasPrefix("/") else { return [] }
            let system = !pattern.hasPrefix("~/")
            guard let base = system ? systemRoot : home else { return [] }
            let relative = system ? String(pattern.dropFirst()) : String(pattern.dropFirst(2))
            return Self.expand(relative, from: base).compactMap { url in
                guard !url.pathComponents.dropFirst(base.pathComponents.count).contains(where: { others.contains($0.lowercased()) })
                else { return nil }
                let verdict = system ? systemSafety?.checkAppLeftover(url) : homeSafety.check(url)
                guard verdict == .ok, !access.needsPermission(url), seen.insert(url.standardizedFileURL.path.lowercased()).inserted
                else { return nil }
                return Leftover(
                    url: url, bytes: Sizer.allocatedBytes(of: url, skipping: access), checkFirst: true, match: match,
                    needsPassword: system, kind: kind)
            }
        }
    }

    /// The existing items a path with `*` names, one folder level at a time.
    static func expand(_ relative: String, from base: URL) -> [URL] {
        var current = [base]
        for part in relative.split(separator: "/").map(String.init) {
            current = current.flatMap { folder -> [URL] in
                guard part.contains("*") else {
                    let next = folder.appendingPathComponent(part)
                    return FileManager.default.fileExists(atPath: next.path) ? [next] : []
                }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                return names.filter { fnmatch(part, $0, 0) == 0 }.map { folder.appendingPathComponent($0) }
            }
        }
        return current
    }
}
