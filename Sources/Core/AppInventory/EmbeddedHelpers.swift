import Foundation

/// Helpers, XPC services, extensions and login items an app carries inside its bundle. Each has its own bundle id, and
/// macOS keeps its data (its sandbox, settings, caches) under that id, not the app's.
extension AppInventory {
    static let embeddedFolders = [
        "Contents/Library/LoginItems", "Contents/XPCServices", "Contents/PlugIns", "Contents/Helpers", "Contents/Library/SystemExtensions",
    ]

    /// Bundle ids of the app's own helpers. Only the folders above are read, never Frameworks: a framework's helper, like an
    /// updater, is shared by every app that ships it. An id from another maker (its first two parts differ) and macOS's own
    /// are left out.
    static func embeddedBundleIDs(in bundle: URL, appID: String) -> [String] {
        let maker = appID.lowercased().split(separator: ".").prefix(2)
        var ids: [String] = []
        for folder in embeddedFolders {
            let url = bundle.appendingPathComponent(folder, isDirectory: true)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] {
                let plist = url.appendingPathComponent(name).appendingPathComponent("Contents/Info.plist")
                guard let id = (NSDictionary(contentsOf: plist) as? [String: Any])?["CFBundleIdentifier"] as? String,
                    id != appID, isValidBundleID(id), id.lowercased().split(separator: ".").prefix(2) == maker,
                    !id.lowercased().hasPrefix("com.apple."), !ids.contains(id)
                else { continue }
                ids.append(id)
            }
        }
        return ids
    }

    /// What the app's helpers left, matched by each helper's exact id, skipping what the app's own matches already hold.
    func helperLeftovers(in bundle: URL, appID: String, besides found: [Leftover]) -> [Leftover] {
        var seen = Set(found.map { $0.url.path.lowercased() })
        return Self.embeddedBundleIDs(in: bundle, appID: appID).flatMap { leftovers(bundleID: $0, name: "") }.compactMap { item in
            guard seen.insert(item.url.path.lowercased()).inserted else { return nil }
            return Leftover(
                url: item.url, bytes: item.bytes, checkFirst: item.checkFirst, match: .embedded, needsPassword: item.needsPassword)
        }
    }
}
