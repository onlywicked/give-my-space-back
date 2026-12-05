public import Foundation
import Platform

/// Which app or part of macOS thousands of known folders belong to, from `notes/catalog/`, with one line for each in
/// this project's words: the place a folder is in says what kind of data it is, the catalog says whose.
public struct FolderCatalog: Sendable {
    /// The catalog's four files, as text.
    public struct Files: Sendable {
        public var apps: String
        public var macos: String
        public var folders: String
        public var bundles: String

        public init(apps: String, macos: String, folders: String, bundles: String) {
            self.apps = apps
            self.macos = macos
            self.folders = folders
            self.bundles = bundles
        }
    }

    public struct Problem: Error, CustomStringConvertible {
        public let file: String
        public let message: String
        public var description: String { "\(file): \(message)" }
    }

    /// A known folder's line, and the app it belongs to when it is an app's.
    public struct Entry: Equatable, Sendable {
        public let title: String
        public let app: String?
    }

    enum Owner: Sendable {
        case app(String)
        case onlyCopy(String)
        case extensionOf(String)
        case feature(String)
        case component
    }

    struct Team: Sendable {
        let name: String
        let vendor: Bool
    }

    private let owners: [String: Owner]
    private let folders: [String: String]
    private let bundles: [String: String]
    private let teams: [String: Team]
    /// The home folder's spellings.
    private var homes: [String]

    public var count: Int { Set(owners.keys).union(folders.keys).count }
    public var bundleCount: Int { bundles.count }

    /// Teams whose groups hold one app's data, by team id: the vendor teams share data between several apps.
    public var teamNames: [String: String] { teams.filter { !$0.value.vendor }.mapValues(\.name) }

    public init(files: Files, home: URL) throws {
        homes = Self.homes(home)
        let apps = try Self.map(files.apps, file: "apps.yaml")
        let macos = try Self.map(files.macos, file: "macos.yaml")
        var owners: [String: Owner] = [:]
        for (name, paths) in try Self.lists(apps["apps"], file: "apps.yaml", key: "apps") {
            for path in paths { owners[try Self.checked(path, file: "apps.yaml")] = .app(name) }
        }
        for path in try Self.list(apps["only-copy"], file: "apps.yaml", key: "only-copy") {
            guard case .app(let name) = owners[try Self.checked(path, file: "apps.yaml")] else {
                throw Problem(file: "apps.yaml", message: "\(path) in only-copy is not listed under an app")
            }
            owners[Self.key(path)] = .onlyCopy(name)
        }
        for (name, paths) in try Self.lists(apps["extensions"], file: "apps.yaml", key: "extensions") {
            for path in paths { owners[try Self.checked(path, file: "apps.yaml")] = .extensionOf(name) }
        }
        for (name, paths) in try Self.lists(macos["features"], file: "macos.yaml", key: "features") {
            for path in paths { owners[try Self.checked(path, file: "macos.yaml")] = .feature(name) }
        }
        for path in try Self.list(macos["components"], file: "macos.yaml", key: "components") {
            owners[try Self.checked(path, file: "macos.yaml")] = .component
        }
        self.owners = owners
        folders = try Self.folderLines(files.folders)
        let bundleFile = try Self.map(files.bundles, file: "bundles.yaml")
        bundles = Dictionary(
            try Self.texts(bundleFile["bundles"], file: "bundles.yaml").map { ($0.key.lowercased(), $0.value) }
        ) { first, _ in first }
        teams = try Self.teams(bundleFile["teams"])
    }

    /// The written lines of `folders.yaml`, each saying more than the folder's name.
    static func folderLines(_ yaml: String) throws -> [String: String] {
        var folders: [String: String] = [:]
        for (path, title) in try texts(try map(yaml, file: "folders.yaml")["folders"], file: "folders.yaml") {
            if title.caseInsensitiveCompare((path as NSString).lastPathComponent) == .orderedSame {
                throw Problem(file: "folders.yaml", message: "the line for \(path) only repeats its name")
            }
            folders[try checked(path, file: "folders.yaml")] = title
        }
        return folders
    }

    static func teams(_ value: Any?) throws -> [String: Team] {
        var teams: [String: Team] = [:]
        for (id, value) in (value as? [String: Any]) ?? [:] {
            guard let team = value as? [String: Any], let name = team["name"] as? String, let vendor = team["vendor"] as? Bool else {
                throw Problem(file: "bundles.yaml", message: "team \(id) needs a name and vendor: true or false")
            }
            teams[id] = Team(name: name, vendor: vendor)
        }
        return teams
    }

    /// Reads `apps.yaml`, `macos.yaml`, `folders.yaml` and `bundles.yaml` from `folder`.
    public static func load(folder: URL, home: URL) throws -> Self {
        func read(_ name: String) throws -> String {
            do {
                return try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            } catch {
                throw Problem(file: name, message: "cannot read: \(error.localizedDescription)")
            }
        }
        let files = Files(
            apps: try read("apps.yaml"), macos: try read("macos.yaml"), folders: try read("folders.yaml"),
            bundles: try read("bundles.yaml"))
        return try Self(files: files, home: home)
    }

    /// The line for `path` when the catalog knows it: by its own entry, or by its shape for update downloads and for
    /// data a maker's apps share.
    public func entry(for path: String) -> Entry? {
        // Not standardizedFileURL: it also turns /private/var into /var.
        var key = Self.key("/" + path.split(separator: "/").joined(separator: "/"))
        if let home = homes.first(where: { key == $0 || key.hasPrefix($0 + "/") }) { key = "~" + key.dropFirst(home.count) }
        if let title = folders[key] { return Entry(title: title, app: nil) }
        if let owner = owners[key] { return Self.entry(owner, at: key) }
        return byShape(key)
    }

    /// The app a bundle id names, also for Setapp's copies, which end in `-setapp`.
    public func appName(bundleID: String) -> String? {
        var id = bundleID.lowercased()
        if id.hasSuffix("-setapp") { id.removeLast("-setapp".count) }
        return bundles[id]
    }

    private func byShape(_ key: String) -> Entry? {
        guard let slash = key.lastIndex(of: "/") else { return nil }
        let parent = key[..<slash]
        let name = key[key.index(after: slash)...]
        if parent == "~/library/caches" {
            for suffix in [".shipit", "-updater"] where name.hasSuffix(suffix) {
                let app = appName(bundleID: String(name.dropLast(suffix.count)))
                return Entry(title: app.map { "\($0) update downloads" } ?? "Downloaded app updates", app: app)
            }
        }
        if parent == "~/library/group containers", let dot = name.firstIndex(of: "."),
            let team = teams[name[..<dot].uppercased()], team.vendor
        {
            return Entry(title: "Data \(team.name) apps share", app: nil)
        }
        return nil
    }
}

extension FolderCatalog {
    /// What an app's file or folder is, by the place it is in, as `{name}` sentences.
    static let places: [(place: String, title: String)] = [
        ("~/library/caches/", "{name} caches"),
        ("~/library/containers/", "{name} sandbox, with its data"),
        ("~/library/group containers/", "Data {name} shares with its extensions"),
        ("~/library/application support/", "{name} data"),
        ("~/library/preferences/", "{name} settings"),
        ("~/library/saved application state/", "{name} windows from last time"),
        ("~/library/httpstorages/", "{name} web data and sign-ins"),
        ("~/library/cookies/", "{name} cookies"),
        ("~/library/webkit/", "{name} web pages and their data"),
        ("~/library/logs/", "{name} logs"),
        ("~/library/application scripts/", "{name} scripts"),
        ("~/library/launchagents/", "{name} background task"),
        ("/library/launchagents/", "{name} background task for every account"),
        ("/library/launchdaemons/", "{name} system background task"),
        ("/library/privilegedhelpertools/", "{name} helper with admin rights"),
        ("/library/application support/", "{name} data for every account"),
        ("/library/preferences/", "{name} settings for every account"),
        ("/library/logs/", "{name} logs for every account"),
        ("~/.", "{name} settings and data"),
    ]

    static func entry(_ owner: Owner, at key: String) -> Entry {
        switch owner {
        case .app(let name):
            if key.hasSuffix(".binarycookies") { return Entry(title: "\(name) cookies", app: name) }
            let title = places.first { key.hasPrefix($0.place) }?.title ?? "{name} data"
            return Entry(title: title.replacingOccurrences(of: "{name}", with: name), app: name)
        case .onlyCopy(let name): return Entry(title: "\(name) data, it may be the only copy", app: name)
        case .extensionOf(let name): return Entry(title: "\(name) extension data", app: nil)
        case .feature(let name): return Entry(title: "macOS \(name) \(kind(at: key))", app: nil)
        case .component:
            let kind = kind(at: key)
            return Entry(title: kind == "data" ? "Part of macOS" : "macOS \(kind)", app: nil)
        }
    }

    private static func kind(at key: String) -> String {
        if key.hasPrefix("~/library/caches/") { return "cache" }
        if key.hasPrefix("~/library/httpstorages/") { return "network data" }
        if key.hasPrefix("~/library/logs/") { return "logs" }
        return "data"
    }

    /// /var, /tmp and /etc are links into /private, so a home there has two spellings.
    static func homes(_ home: URL) -> [String] {
        let given = key(home.standardizedFileURL.path)
        if given.hasPrefix("/private/") { return [given, String(given.dropFirst("/private".count))] }
        if ["/var/", "/tmp/", "/etc/"].contains(where: given.hasPrefix) { return [given, "/private" + given] }
        return [given]
    }

    /// Paths compare the way APFS names do by default: in one Unicode form and without case.
    static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    static func checked(_ path: String, file: String) throws -> String {
        guard path.hasPrefix("~/") || path.hasPrefix("/") else { throw Problem(file: file, message: "\(path) starts with ~/ or /") }
        return key(path)
    }

    static func map(_ yaml: String, file: String) throws -> [String: Any] {
        do {
            guard let map = try SafeYAML.load(yaml: yaml) as? [String: Any] else { throw Problem(file: file, message: "is a YAML map") }
            return map
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem(file: file, message: "is not valid YAML: \(error)")
        }
    }

    static func list(_ value: Any?, file: String, key: String) throws -> [String] {
        guard let list = value as? [String] else { throw Problem(file: file, message: "\(key) is a list of paths") }
        return list
    }

    static func lists(_ value: Any?, file: String, key: String) throws -> [String: [String]] {
        guard let map = value as? [String: Any] else { throw Problem(file: file, message: "\(key) maps a name to its paths") }
        return try map.mapValues { try list($0, file: file, key: key) }
    }

    static func texts(_ value: Any?, file: String) throws -> [String: String] {
        guard let map = value as? [String: String] else { throw Problem(file: file, message: "maps each key to one line of text") }
        return map
    }
}

extension FolderCatalog {
    /// The catalog that ships with the app, read once, for `home`.
    public static func builtIn(home: URL) -> FolderCatalog? {
        guard var catalog = shared else { return nil }
        catalog.homes = homes(home)
        return catalog
    }

    private static let shared: FolderCatalog? = NotesLoader.locateBuiltIn().flatMap {
        try? load(folder: $0.appendingPathComponent("catalog", isDirectory: true), home: URL(fileURLWithPath: "/"))
    }
}
