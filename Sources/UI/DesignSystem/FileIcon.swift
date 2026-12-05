public import AppKit

/// The Finder icon of a file, read once per path and kept: lists redraw often, and reading an icon touches the disk.
@MainActor
public enum FileIcon {
    private static var cache: [String: NSImage] = [:]

    public static func of(_ path: String) -> NSImage {
        if let known = cache[path] { return known }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}

/// The icon of the first installed app among some bundle ids, read once per list of ids and kept.
@MainActor
public enum AppIcon {
    private static var cache: [[String]: NSImage?] = [:]

    public static func of(bundleIDs: [String]) -> NSImage? {
        guard !bundleIDs.isEmpty else { return nil }
        if let known = cache[bundleIDs] { return known }
        let url = bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        cache[bundleIDs] = icon
        return icon
    }
}
