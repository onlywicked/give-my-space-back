import Foundation

/// The apps this Mac has, from Launch Services' registry, and whether a Library item belongs to none of them.
public enum InstalledApps {
    static let lsregister =
        "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"

    /// Lowercased bundle ids of every registered bundle whose path still exists, including apps on other disks and
    /// helpers inside app bundles. About ten seconds: call once per scan.
    public static func bundleIDs() -> Set<String> {
        guard let dump = ProcessRunner.run(lsregister, ["-dump"])?.output else { return [] }
        return bundleIDs(inDump: dump, home: NSHomeDirectory()) { FileManager.default.fileExists(atPath: $0) }
    }

    /// Copies parked in the Trash are not installed: the person's own Trash, or a disk's Trash for a user. A `.Trash`
    /// folder anywhere else can hold a real install.
    static func inTrash(_ path: String, home: String) -> Bool {
        if path.hasPrefix(home + "/.Trash/") { return true }
        return path.range(of: #"^(/Volumes/[^/]+)?/\.Trashes/[0-9]+/"#, options: .regularExpression) != nil
    }

    /// Parallels makes an app in `~/Applications (Parallels)` for each Windows program: a shortcut, not a Mac app.
    static func isParallelsShortcut(_ path: String, home: String) -> Bool { path.hasPrefix(home + "/Applications (Parallels)/") }

    static func bundleIDs(inDump dump: String, home: String = "", exists: (String) -> Bool) -> Set<String> {
        var ids: Set<String> = []
        var path: String?
        for line in dump.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("----") {
                path = nil
            } else if line.hasPrefix("path:") {
                let value = line.dropFirst("path:".count).trimmingCharacters(in: .whitespaces)
                // "/Applications/My App (Beta).app (0x3)": the last parenthesized part is the record number.
                path = value.range(of: " (0x", options: .backwards).map { String(value[..<$0.lowerBound]) } ?? value
            } else if line.hasPrefix("identifier:"), let path,
                home.isEmpty || !(inTrash(path, home: home) || isParallelsShortcut(path, home: home)),
                exists(path)
            {
                ids.insert(line.dropFirst("identifier:".count).trimmingCharacters(in: .whitespaces).lowercased())
            }
        }
        return ids
    }

    /// True when `name` (a Library file or folder name) is an app's bundle id that no installed app owns.
    /// Anything uncertain counts as owned: a vendor name, macOS's own data, a helper of an installed app.
    public static func isLeftover(name: String, installed: Set<String>) -> Bool {
        guard let id = bundleID(inName: name) else { return false }
        if systemPrefixes.contains(where: id.hasPrefix) { return false }
        // The vendor's own name, like "adobe" in com.adobe.dunamis: any installed app of that vendor may use it.
        let vendor = id.split(separator: ".")[1]
        return !installed.contains { app in
            app == id || id.hasPrefix(app + ".") || app.hasPrefix(id + ".") || app.split(separator: ".").dropFirst().contains(vendor)
        }
    }

    /// macOS's own data, including parts not named com.apple, like printing.
    static let systemPrefixes = ["com.apple.", "org.cups.", "org.openssh.", "org.python.python"]

    static func bundleID(inName name: String) -> String? {
        var id = name
        for suffix in [".plist", ".savedState", ".binarycookies", ".sfl2", ".sfl3", ".sfl4"] where id.hasSuffix(suffix) {
            id = String(id.dropLast(suffix.count))
        }
        // Shared settings of an app group, like group.com.example.app.
        if id.hasPrefix("group.") { id = String(id.dropFirst("group.".count)) }
        // A group container named by team, like Q6L2SF6YDW.com.example.app.
        if let team = id.firstMatch(of: /^[A-Z0-9]{10}\./) { id = String(id[team.range.upperBound...]) }
        let parts = id.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }),
            parts[0].allSatisfy(\.isLetter)
        else { return nil }
        return parts.joined(separator: ".")
    }
}
