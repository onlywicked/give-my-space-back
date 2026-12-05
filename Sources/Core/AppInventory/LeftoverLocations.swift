public import Foundation
import Platform

/// Where apps leave files, read from `data/app-leftovers.yaml`: the format is described at the top of that file.
public struct LeftoverLocations: Sendable {
    /// One place an app may leave something: a single item, or every item in the folder whose name matches a pattern.
    public struct Place: Sendable {
        public let folder: String
        public let item: String?
        public let pattern: String?
        public let kind: String
        public let review: Bool
        public let shared: Bool
        /// Examples for an app with the id `com.example.App` named `Example`, relative to the Library folder.
        public let finds: [String]
        public let leaves: [String]

        /// Found by the app's name rather than its bundle id.
        public var byName: Bool { (item ?? pattern ?? "").contains("{name}") }
    }

    /// Places one app keeps outside the usual folders, by its bundle ids: paths from the home folder, with `*` inside a
    /// folder level.
    public struct AppPlaces: Sendable {
        public let ids: [String]
        public let kind: String
        public let paths: [String]
        /// Examples, relative to the home folder.
        public let finds: [String]
        public let leaves: [String]
    }

    public let home: [Place]
    public let system: [Place]
    public let plugIns: [String]
    public let browserProfiles: [String: String]
    public let chromiumWallets: [String: String]
    public let firefoxWallets: [String: String]
    public var apps: [AppPlaces] = []
    /// Folders in `~/Library/Application Support` where browsers find native messaging hosts.
    public var nativeMessaging: [String] = []
    /// Bundle id prefixes and lowercased names of apps removed only with their maker's own uninstaller.
    public var vendorUninstallIDs: [String] = []
    public var vendorUninstallNames: [String] = []

    /// Whether the app is one removed only with its maker's own uninstaller.
    public func needsVendorUninstaller(bundleID: String, name: String) -> Bool {
        vendorUninstallIDs.contains { bundleID.lowercased().hasPrefix($0.lowercased()) }
            || vendorUninstallNames.contains(name.lowercased())
    }

    public static let empty = Self(home: [], system: [], plugIns: [], browserProfiles: [:], chromiumWallets: [:], firefoxWallets: [:])

    /// The file shipped with the app. When it is missing or does not load, `loadError` says why and no leftovers are found.
    public static let builtIn: Self = {
        guard let url = locateBuiltIn() else { return .empty }
        return (try? load(url)) ?? .empty
    }()

    /// Why the built-in file did not load, for Doctor; nil when it loaded.
    public static var loadError: String? {
        guard let url = locateBuiltIn() else { return "data/app-leftovers.yaml is missing" }
        do {
            _ = try load(url)
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// `GMSB_DATA`, then a `data` folder in the app bundle or beside the CLI install, then the package checkout.
    public static func locateBuiltIn(
        executable: URL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    ) -> URL? {
        DataFiles.locate("app-leftovers.yaml", executable: executable)
    }

    public static func load(_ url: URL) throws -> Self {
        try decode(String(contentsOf: url, encoding: .utf8))
    }
}

/// A problem in the leftovers file, with where it is.
public struct LocationsError: Error, CustomStringConvertible {
    public let description: String
}

extension LeftoverLocations {
    static func decode(_ yaml: String) throws -> Self {
        guard let root = try SafeYAML.load(yaml: yaml) as? [String: Any] else { throw LocationsError(description: "not a YAML mapping") }
        try only(
            root, ["version", "home", "system", "plug-ins", "browser-profiles", "wallets", "apps", "native-messaging", "vendor-uninstall"],
            at: "the file")
        guard root["version"] as? Int == 1 else { throw LocationsError(description: "version must be 1") }
        let home = try places(root["home"], at: "home")
        let system = try places(root["system"], at: "system")
        for place in system where !PathSafety.appLeftoverFolders.contains("Library/" + place.folder) {
            throw LocationsError(description: "system: /Library/\(place.folder) is not a folder the app allows")
        }
        guard let plugIns = root["plug-ins"] as? [String], plugIns.allSatisfy(isRelative) else {
            throw LocationsError(description: "plug-ins must be a list of folders")
        }
        for folder in plugIns where !PathSafety.appLeftoverFolders.contains("Library/" + folder) {
            throw LocationsError(description: "plug-ins: /Library/\(folder) is not a folder the app allows")
        }
        guard let browsers = root["browser-profiles"] as? [String: String], browsers.values.allSatisfy(isRelative) else {
            throw LocationsError(description: "browser-profiles must map bundle ids to folders")
        }
        guard let wallets = root["wallets"] as? [String: Any], let chromium = wallets["chromium"] as? [String: String],
            let firefox = wallets["firefox"] as? [String: String]
        else { throw LocationsError(description: "wallets needs chromium and firefox") }
        let vendor = root["vendor-uninstall"] as? [String: Any] ?? [:]
        try only(vendor, ["ids", "names"], at: "vendor-uninstall")
        guard let vendorIDs = vendor["ids"] as? [String] ?? (vendor.isEmpty ? [] : nil),
            let vendorNames = vendor["names"] as? [String] ?? (vendor.isEmpty ? [] : nil)
        else { throw LocationsError(description: "vendor-uninstall needs ids and names") }
        return Self(
            home: home, system: system, plugIns: plugIns, browserProfiles: browsers, chromiumWallets: chromium, firefoxWallets: firefox,
            apps: try appPlaces(root["apps"]), nativeMessaging: try folders(root["native-messaging"], at: "native-messaging"),
            vendorUninstallIDs: vendorIDs, vendorUninstallNames: vendorNames.map { $0.lowercased() })
    }

    private static func folders(_ raw: Any?, at section: String) throws -> [String] {
        guard let raw else { return [] }
        guard let list = raw as? [String], list.allSatisfy(isRelative) else {
            throw LocationsError(description: "\(section) must be a list of folders")
        }
        return list
    }

    private static func appPlaces(_ raw: Any?) throws -> [AppPlaces] {
        guard let raw else { return [] }
        guard let list = raw as? [[String: Any]] else { throw LocationsError(description: "apps must be a list") }
        return try list.enumerated().map { index, map in
            let at = "apps entry \(index + 1)"
            try only(map, ["ids", "kind", "paths", "finds", "leaves"], at: at)
            guard let ids = map["ids"] as? [String], !ids.isEmpty else { throw LocationsError(description: "\(at): ids") }
            guard let kind = map["kind"] as? String, !kind.isEmpty else { throw LocationsError(description: "\(at): kind") }
            guard let paths = map["paths"] as? [String], !paths.isEmpty else { throw LocationsError(description: "\(at): paths") }
            if let bad = paths.first(where: { !$0.hasPrefix("~/") || !isRelative(String($0.dropFirst(2))) }) {
                throw LocationsError(description: "\(at): path \(bad) must start with ~/, without ..")
            }
            guard let finds = map["finds"] as? [String], !finds.isEmpty else {
                throw LocationsError(description: "\(at): finds needs at least one example")
            }
            return AppPlaces(ids: ids, kind: kind, paths: paths, finds: finds, leaves: map["leaves"] as? [String] ?? [])
        }
    }

    private static func places(_ raw: Any?, at section: String) throws -> [Place] {
        guard let list = raw as? [[String: Any]], !list.isEmpty else { throw LocationsError(description: "\(section) must be a list") }
        return try list.enumerated().map { index, map in
            let at = "\(section) entry \(index + 1)"
            try only(map, ["folder", "item", "pattern", "kind", "review", "shared", "finds", "leaves"], at: at)
            guard let folder = map["folder"] as? String, isRelative(folder) else { throw LocationsError(description: "\(at): folder") }
            let item = map["item"] as? String
            let pattern = map["pattern"] as? String
            guard (item == nil) != (pattern == nil) else { throw LocationsError(description: "\(at): needs item or pattern, not both") }
            if let item, (!item.contains("{id}") && !item.contains("{name}")) || item.contains("/") {
                throw LocationsError(description: "\(at): item names one file with {id} or {name}")
            }
            if let pattern {
                guard pattern.contains("{id}") || pattern.contains("{name}"),
                    (try? NSRegularExpression(pattern: Place.expand(pattern, id: "a.b", name: "Name", escape: true))) != nil
                else { throw LocationsError(description: "\(at): pattern must be a regular expression with {id} or {name}") }
            }
            guard let kind = map["kind"] as? String, !kind.isEmpty else { throw LocationsError(description: "\(at): kind") }
            guard let finds = map["finds"] as? [String], !finds.isEmpty else {
                throw LocationsError(description: "\(at): finds needs at least one example")
            }
            return Place(
                folder: folder, item: item, pattern: pattern, kind: kind, review: map["review"] as? Bool ?? false,
                shared: map["shared"] as? Bool ?? false, finds: finds, leaves: map["leaves"] as? [String] ?? [])
        }
    }

    private static func only(_ map: [String: Any], _ keys: Set<String>, at: String) throws {
        if let unknown = map.keys.filter({ !keys.contains($0) }).min() {
            throw LocationsError(description: "\(at): unknown key \(unknown)")
        }
    }

    private static func isRelative(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
    }
}

extension LeftoverLocations.Place {
    /// `{id}` and `{name}` filled in; for a pattern, escaped so they match only themselves.
    static func expand(_ template: String, id: String, name: String, escape: Bool) -> String {
        let fill = { (text: String) in escape ? NSRegularExpression.escapedPattern(for: text) : text }
        return template.replacingOccurrences(of: "{id}", with: fill(id)).replacingOccurrences(of: "{name}", with: fill(name))
    }

    /// The items of this place for an app, in `library` (`~/Library` or `/Library`).
    func items(in library: URL, id: String, name: String) -> [URL] {
        let folder = library.appendingPathComponent(self.folder, isDirectory: true)
        if let item {
            let url = folder.appendingPathComponent(Self.expand(item, id: id, name: name, escape: false))
            return FileManager.default.fileExists(atPath: url.path) ? [url] : []
        }
        guard let pattern, let regex = try? NSRegularExpression(pattern: Self.expand(pattern, id: id, name: name, escape: true)),
            let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return [] }
        return names.filter { regex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }.sorted()
            .map { folder.appendingPathComponent($0) }
    }
}
