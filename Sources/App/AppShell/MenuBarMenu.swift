import AppKit
import CleanFeature
public import DesignSystem
import DiskMapFeature
import DiskUsage
public import SwiftUI

/// The free space in the menu bar, as an icon and a size.
public struct MenuBarLabel: View {
    let space: FreeSpace

    public init(space: FreeSpace) { self.space = space }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "internaldrive")
            Text(space.text)
        }
        .accessibilityLabel("\(space.text) free on Macintosh HD")
    }
}

/// The menu under it: a native menu with the disk, the one thing to do next, and the app's own items.
public struct MenuBarMenu: View {
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some View {
        let disk = DiskSpace.current()
        Text("Macintosh HD")
        Text("\(Format.bytes(disk.free)) free of \(Format.bytes(disk.total))")
        if LowSpace.isLow(free: disk.free, total: disk.total) { Text("Low on space") }
        Divider()
        if app.clean.totalBytes > 0 {
            Button("Clean \(Format.bytes(app.clean.totalBytes))…") { show(.clean) }
        } else {
            Button("Scan Your Mac…") { show(.clean) }
        }
        if let lastScan = app.clean.lastScan { Text("Last scan \(Format.relative(lastScan))") }
        Divider()
        Button("Map Your Disk…") { mapDisk() }
        if let measured = app.diskMap.measuredAt { Text("Measured \(Format.relative(measured))") }
        Divider()
        Button("Open GiveMySpaceBack") { show(nil) }
        SettingsLink { Text("Settings…") }.keyboardShortcut(",")
        Divider()
        Button("Quit GiveMySpaceBack") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    /// Opens Disk Map and measures the disk again, unless it is measuring now.
    private func mapDisk() {
        show(.diskMap)
        if !app.diskMap.isWorking { Task { await app.diskMap.refresh() } }
    }

    private func show(_ tab: AppTab?) {
        if let tab {
            app.tab = tab
            if app.clean.phase != .scanning, app.clean.totalBytes > 0 { app.clean.backToResults() }
        }
        openWindow(id: "main")
        NSApp.activate()
    }
}
