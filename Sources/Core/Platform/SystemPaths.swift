public import Foundation

/// The only places outside the home folder that rules may clean, and only with an administrator's password. Every one
/// is a log, crash report or cache folder macOS makes again, a macOS installer the person downloaded, or Apple's shared
/// sound library, which GarageBand, Logic Pro, MainStage and Final Cut Pro download again.
public enum SystemPaths {
    /// Folders whose contents admin rules may name, relative to the system root.
    static let folders = ["private/var/log", "private/var/db/diagnostics", "Library/Logs", "Library/Caches"]
    /// Items admin rules may name directly in /Applications.
    static let applications = "Install macOS *.app"
    /// Folders admin rules may name as a whole: Apple's shared sound library.
    static let wholeFolders = ["Library/Application Support/GarageBand", "Library/Application Support/Logic", "Library/Audio/Apple Loops"]

    /// System places size-only rules may name, as a whole, to show how much room they take: never removed by the app.
    static let sizeOnly = [
        "System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime", "Library/Developer/CoreSimulator/Images/Inbox",
        "private/var/db/uuidtext", "Users/Deleted Users",
    ]

    /// Places in the home folder shown for size only: never cleaned, and only manual rules may name them.
    public static let homeSizeOnly = ["Library/Mobile Documents"]

    /// True when a size-only rule's `/` pattern names one of the places shown for size.
    public static func allowsSizeOnly(pattern: String) -> Bool {
        guard pattern.hasPrefix("/") else { return false }
        return sizeOnly.contains(String(pattern.dropFirst()))
    }

    /// True when a rule's `/` pattern names something inside an allowed place. Checked when a rule is read.
    public static func allows(pattern: String) -> Bool {
        guard pattern.hasPrefix("/") else { return false }
        let parts = pattern.split(separator: "/").map(String.init)
        guard !parts.contains(".."), !parts.contains(".") else { return false }
        return allows(parts)
    }

    static func allows(_ parts: [String]) -> Bool {
        if parts.count == 2, parts[0] == "Applications" { return fnmatch(applications, parts[1], 0) == 0 }
        if wholeFolders.contains(parts.joined(separator: "/")) { return true }
        return folders.contains { folder in
            let prefix = folder.split(separator: "/").map(String.init)
            return parts.count > prefix.count && Array(parts.prefix(prefix.count)) == prefix
        }
    }
}

extension PathSafety {
    /// Whether an admin rule may remove `url`: inside an allowed place under the system root, never an allowed folder
    /// itself, and with no symlink anywhere below the system root.
    /// Whether a size-only rule may size `url`: exactly one of the places shown for size, with no symlink on the way.
    public func checkSizeOnly(_ url: URL) -> PathVerdict {
        if let verdict = checkHomeSizeOnly(url) { return verdict }
        let rootParts = Self.privateSpelling(systemRoot.absoluteURL.pathComponents)
        let parts = Self.privateSpelling(url.absoluteURL.pathComponents)
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else {
            return .refused("outside the system folders")
        }
        let relative = Array(parts.dropFirst(rootParts.count))
        guard SystemPaths.sizeOnly.contains(relative.joined(separator: "/")) else { return .refused("not a place shown for size") }
        var current = URL(fileURLWithPath: NSString.path(withComponents: rootParts))
        for part in relative {
            current.appendPathComponent(part)
            if (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return .refused("symlink at \(current.path)")
            }
        }
        return .ok
    }

    /// A place in the home folder shown for size, itself and nothing in it. Nil for a path outside the home.
    private func checkHomeSizeOnly(_ url: URL) -> PathVerdict? {
        let homeParts = home.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > homeParts.count, Array(parts.prefix(homeParts.count)) == homeParts else { return nil }
        let relative = parts.dropFirst(homeParts.count).joined(separator: "/")
        guard SystemPaths.homeSizeOnly.contains(where: { $0.caseInsensitiveCompare(relative) == .orderedSame }) else {
            return .refused("not a place shown for size")
        }
        var current = home
        for part in parts.dropFirst(homeParts.count) {
            current.appendPathComponent(part)
            if (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return .refused("symlink at \(current.path)")
            }
        }
        return .ok
    }

    public func checkSystem(_ url: URL) -> PathVerdict {
        // Not standardized: that turns /private/var into /var. Both spellings become /private/var instead, and a path
        // with . or .. is refused.
        let rootParts = Self.privateSpelling(systemRoot.absoluteURL.pathComponents)
        let parts = Self.privateSpelling(url.absoluteURL.pathComponents)
        guard !parts.contains(".."), !parts.contains(".") else { return .refused("not a plain path") }
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else {
            return .refused("outside the system folders")
        }
        let relative = Array(parts.dropFirst(rootParts.count))
        guard SystemPaths.allows(relative) else { return .refused("not a place admin rules may clean") }
        var current = URL(fileURLWithPath: NSString.path(withComponents: rootParts))
        for part in relative {
            current.appendPathComponent(part)
            if (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return .refused("symlink at \(current.path)")
            }
        }
        return .ok
    }

    /// `/var`, `/tmp` and `/etc` are links to the same folders in `/private`; this spells them the `/private` way.
    public static func privateSpelling(_ parts: [String]) -> [String] {
        guard parts.count > 1, parts[0] == "/", ["var", "tmp", "etc"].contains(parts[1]) else { return parts }
        return ["/", "private"] + parts.dropFirst()
    }
}

extension PathSafety {
    /// System folders where apps leave files for everyone on this Mac. Uninstall may move an item directly inside one.
    public static let appLeftoverFolders = [
        "Library/LaunchDaemons", "Library/LaunchAgents", "Library/PrivilegedHelperTools", "Library/Application Support",
        "Library/Caches", "Library/Preferences", "Library/Logs", "private/var/db/receipts",
        "Library/Audio/Plug-Ins/Components", "Library/Audio/Plug-Ins/VST", "Library/Audio/Plug-Ins/VST3", "Library/Audio/Plug-Ins/HAL",
        "Library/PreferencePanes", "Library/Input Methods", "Library/Screen Savers", "Library/Internet Plug-Ins", "Library/QuickLook",
        "Library/ColorPickers", "Library/Automator", "Library/Dictionaries", "Library/Services", "Library/Spotlight",
        "Library/Contextual Menu Items",
    ]

    /// Whether uninstall may move `url` as root: directly inside one of `appLeftoverFolders`, not a symlink, and never
    /// macOS's own.
    public func checkAppLeftover(_ url: URL) -> PathVerdict {
        let rootParts = Self.privateSpelling(systemRoot.absoluteURL.pathComponents)
        let parts = Self.privateSpelling(url.absoluteURL.pathComponents)
        guard !parts.contains(".."), !parts.contains("."), parts.count >= rootParts.count + 3,
            Array(parts.prefix(rootParts.count)) == rootParts
        else { return .refused("not directly in a system Library folder") }
        let relative = Array(parts.dropFirst(rootParts.count))
        let folder = relative.dropLast().joined(separator: "/")
        guard let name = relative.last, Self.appLeftoverFolders.contains(folder) else { return .refused("not an app leftover folder") }
        guard !name.lowercased().hasPrefix("com.apple.") else { return .refused("part of macOS") }
        if folder == "private/var/db/receipts", !(name.hasSuffix(".plist") || name.hasSuffix(".bom")) {
            return .refused("not an install record")
        }
        if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { return .refused("a symlink") }
        return .ok
    }
}
