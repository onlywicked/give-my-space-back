import AppKit
import DesignSystem
import DiskUsage
import SwiftUI
import UniformTypeIdentifiers

/// A row's icon: the item's own Finder icon, or the app's icon for a folder named for an installed app, with a dot in
/// the color of its tile on the map. A folder the app may not read keeps the plain folder icon, with a lock: reading
/// its own icon could make macOS ask for access.
struct DiskItemIcon: View {
    let item: DiskItem
    let color: Color

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: DiskItemIcons.icon(for: item)).resizable().interpolation(.high).frame(width: 32, height: 32)
            if item.needsAccess {
                Image(systemName: "lock.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 13, height: 13)
                    .background(Circle().fill(Palette.warning))
            } else {
                Circle().fill(color).frame(width: 10, height: 10).overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

@MainActor
enum DiskItemIcons {
    private static var apps: [String: NSImage?] = [:]

    static func icon(for item: DiskItem) -> NSImage {
        if item.needsAccess || item.protectedByMacOS { return NSWorkspace.shared.icon(for: .folder) }
        if let app = appIcon(forFolderNamed: item.name) { return app }
        return FileIcon.of(item.url.path)
    }

    /// The icon of the installed app a folder is named for, like `us.zoom.xos`, `group.com.example.App`,
    /// `TEAMID.com.example.App` or `com.example.App.savedState`, by the longest start of the name that is an app's id.
    static func appIcon(forFolderNamed name: String) -> NSImage? {
        if let known = apps[name] { return known }
        let id = bundleID(inName: name)
        var found: NSImage?
        if let id {
            let parts = id.split(separator: ".")
            for count in stride(from: parts.count, through: 2, by: -1) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.prefix(count).joined(separator: ".")) {
                    found = NSWorkspace.shared.icon(forFile: url.path)
                    break
                }
            }
        }
        apps[name] = found
        return found
    }

    /// The bundle id a folder or file name holds, without the suffixes and prefixes macOS adds. Nil for a name that is not
    /// shaped like one.
    nonisolated static func bundleID(inName name: String) -> String? {
        guard !name.contains(" ") else { return nil }
        var id = name
        for suffix in [".savedState", ".binarycookies", ".plist"] where id.hasSuffix(suffix) { id.removeLast(suffix.count) }
        if id.hasPrefix("group.") { id.removeFirst("group.".count) }
        var parts = id.split(separator: ".").map(String.init)
        if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }) { parts.removeFirst() }
        guard parts.count >= 2, !parts.contains(where: \.isEmpty) else { return nil }
        return parts.joined(separator: ".")
    }
}
