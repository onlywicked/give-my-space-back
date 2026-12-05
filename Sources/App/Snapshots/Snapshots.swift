import AppInventory
import AppKit
import AppShell
import AppsFeature
import CleanFeature
import DesignSystem
import DiskMapFeature
import DiskUsage
import Foundation
import Maintenance
import OptimizeFeature
import Platform
import RulesFeature
import SwiftUI
import TestSupport

/// Renders every screen to PNGs offscreen, then quits: `swift run Snapshots <folder>`. `swift run Snapshots <folder> Optimize`
/// renders every screen of that tab instead.
/// Used to check the UI without a visible window. Never shipped in the app.
@main
@MainActor
enum Snapshots {
    /// `GMSB_LIGHT=1` renders every screen in light mode.
    static let light = ProcessInfo.processInfo.environment["GMSB_LIGHT"] == "1"
    static var scheme: ColorScheme { light ? .light : .dark }

    // swiftlint:disable:next unused_declaration - called by @main
    static func main() {
        let arguments = CommandLine.arguments
        let extra = arguments.count == 3 && ["Settings", "Doctor"].contains(arguments[2]) ? arguments[2] : nil
        let only = arguments.count == 3 ? AppTab(rawValue: arguments[2]) : nil
        guard arguments.count == 2 || only != nil || extra != nil else {
            let tabs = AppTab.allCases.map(\.rawValue).joined(separator: ", ")
            FileHandle.standardError.write(Data("usage: Snapshots <output folder> [\(tabs)]\n".utf8))
            exit(2)
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        // Run from the package, this tool has no bundle, so it borrows the app's icon for the screens that show it.
        if let icon = NSImage(contentsOfFile: "Resources/AppIcon.icns") { application.applicationIconImage = icon }
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        Task {
            if let extra {
                await panel(extra, into: folder, app: AppState())
            } else {
                await run(into: folder, app: AppState(), only: only)
            }
        }
        application.run()
    }

    static func run(into folder: URL, app: AppState, only: AppTab?) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 1000, height: 720), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.appearance = NSAppearance(named: Self.light ? .aqua : .darkAqua)
        window.contentView = NSHostingView(
            rootView: RootView().environment(app).frame(width: 1000, height: 720).preferredColorScheme(Self.scheme))
        window.orderBack(nil)

        func shot(_ name: String, settle: Double = 1.5) async {
            FileHandle.standardError.write(Data("snapshot \(name)\n".utf8))
            try? await Task.sleep(for: .seconds(settle))
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }

        if let only {
            await flow(for: only, window: window, app: app, shot: shot)
            NSApp.terminate(nil)
            return
        }
        app.tab = .clean
        await shot("01-clean-ready")
        await app.clean.scan()
        await shot("02-clean-results")
        app.tab = .aiTools
        await app.ai.scan()
        await shot("03-ai-results")
        app.tab = .apps
        await app.apps.load()
        await shot("04-apps", settle: 2)
        app.apps.section = .startup
        await shot("05-apps-startup")
        app.tab = .optimize
        await app.optimize.checkAll()
        await shot("07-optimize")
        app.tab = .rules
        await shot("08-rules", settle: 3)
        app.tab = .diskMap
        await shot("06-disk-map-loading", settle: 3)
        for _ in 0..<90 where app.diskMap.isLoading { try? await Task.sleep(for: .seconds(1)) }
        await shot("06-disk-map")
        try? "\(app.diskMap.pending)".write(to: folder.appendingPathComponent("disk-map-pending.txt"), atomically: true, encoding: .utf8)

        NSApp.terminate(nil)
    }

    /// The Settings or Doctor window, rendered on its own.
    static func panel(_ name: String, into folder: URL, app: AppState) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = name == "Doctor" ? NSSize(width: 640, height: 600) : NSSize(width: 640, height: 620)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.appearance = NSAppearance(named: Self.light ? .aqua : .darkAqua)
        let root = name == "Doctor" ? AnyView(DoctorView()) : AnyView(SettingsView())
        window.contentView = NSHostingView(rootView: root.environment(app).preferredColorScheme(Self.scheme))
        window.orderBack(nil)
        try? await Task.sleep(for: .seconds(name == "Doctor" ? 4 : 1.5))
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name.lowercased()).png"))
        NSApp.terminate(nil)
    }

    /// Every screen of one tab, in the order a person meets them.
    static func flow(for tab: AppTab, window: NSWindow, app: AppState, shot: (String, Double) async -> Void) async {
        switch tab {
        case .clean:
            await cleanFlow(window: window, app: app, shot: shot)
        case .apps:
            await appsFlow(app: app, window: window, shot: shot)
        case .aiTools:
            app.tab = .aiTools
            await shot("ai-0-start", 1)
            Task { await app.ai.scan() }
            await shot("ai-1-scanning", 1)
            for _ in 0..<120 where app.ai.phase != .results { try? await Task.sleep(for: .seconds(1)) }
            await shot("ai-2-results", 2)
        case .diskMap:
            app.tab = .diskMap
            await shot("map-1-ready", 1.5)
            Task { await app.diskMap.load() }
            await shot("map-2-sizing", 4)
            for _ in 0..<300 where app.diskMap.isLoading { try? await Task.sleep(for: .seconds(1)) }
            await shot("map-3-done", 2)
            app.diskMap.section = .insights
            await shot("map-4-insights", 1.5)
            app.diskMap.section = .map
            await growthShot(app: app, shot: shot)
            await selectAndFilesShots(app: app, shot: shot)
        case .rules:
            app.tab = .rules
            await shot("rules-1-list", 3)
            app.rules.search = "unity"
            await shot("rules-2-no-match", 1)
            app.rules.search = ""
        case .optimize:
            await optimizeFlow(window: window, app: app, shot: shot)
        }
    }

    /// Disk Map inside the home folder: Select mode with two items ticked, then the folder's largest files.
    private static func selectAndFilesShots(app: AppState, shot: (String, Double) async -> Void) async {
        guard let home = app.diskMap.items.first(where: { $0.url.standardizedFileURL == app.diskMap.home }) else { return }
        await app.diskMap.open(home)
        for _ in 0..<300 where app.diskMap.isLoading { try? await Task.sleep(for: .seconds(1)) }
        app.diskMap.isSelecting = true
        let choosable = app.diskMap.items.filter { app.diskMap.canSelect($0) }.suffix(2)
        app.diskMap.selection = Set(choosable.map(\.id))
        await shot("map-6-select", 1.5)
        app.diskMap.isSelecting = false
        app.diskMap.section = .files
        await shot("map-7-files-finding", 2)
        for _ in 0..<150 where app.diskMap.isFindingFiles { try? await Task.sleep(for: .seconds(1)) }
        await shot("map-8-files", 1.5)
        app.diskMap.section = .map
        await catalogShot(app: app, shot: shot)
    }

    /// Disk Map in Library, then in Containers, where the folder catalog names the app or part of macOS of each sandbox.
    private static func catalogShot(app: AppState, shot: (String, Double) async -> Void) async {
        for (name, file) in [("Library", "map-9-library"), ("Containers", "map-10-containers")] {
            guard let item = app.diskMap.items.first(where: { $0.name == name }) else { return }
            await app.diskMap.open(item)
            for _ in 0..<300 where app.diskMap.isLoading { try? await Task.sleep(for: .seconds(1)) }
            await shot(file, 2)
        }
    }

    /// Disk Map measured again after an earlier, smaller measurement three days ago, so growth shows on the screen.
    private static func growthShot(app: AppState, shot: (String, Double) async -> Void) async {
        let earlier = app.diskMap.items.enumerated().map { index, item in
            DiskItem(
                url: item.url, name: item.name, bytes: index.isMultiple(of: 3) ? item.bytes * 8 / 10 : item.bytes, isFolder: item.isFolder,
                needsAccess: item.needsAccess, label: item.label, complete: item.complete)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        SavedScans.standard(home: home).save(earlier, of: app.diskMap.current, at: Date().addingTimeInterval(-3 * 86_400))
        await app.diskMap.refresh()
        await shot("map-5-growth", 1.5)
    }

    /// Every Optimize screen. The real checks run; nothing is fixed: the finished screen comes from a model whose run is fake.
    static func optimizeFlow(window: NSWindow, app: AppState, shot: (String, Double) async -> Void) async {
        app.tab = .optimize
        await shot("optimize-0-start", 0.6)
        Task { await app.optimize.checkAll() }
        await shot("optimize-1-checking", 0.4)
        for _ in 0..<60 where app.optimize.phase == .checking { try? await Task.sleep(for: .seconds(1)) }
        await shot("optimize-2-result", 1.5)
        app.optimize.showsAll = true
        await shot("optimize-3-all", 1.5)
        app.optimize.showsAll = false
        let fake = OptimizeModel(
            check: { ["remove-broken-launch-agents", "repair-preferences"].contains($0.id) ? .found("2 found") : .skip("None found") },
            run: { tasks in tasks.map { MaintenanceResult(taskID: $0.id, succeeded: true, message: "2 moved to the Trash") } })
        window.contentView = NSHostingView(
            rootView: OptimizeView(model: fake).frame(width: 1000, height: 720).windowTint(.optimize).preferredColorScheme(Self.scheme))
        await fake.checkAll()
        await shot("optimize-4-recommended", 1)
        await fake.runSelected()
        await shot("optimize-5-done", 1)
    }

    /// Every Apps screen. Nothing is uninstalled: the summary is drawn from sample numbers.
    static func appsFlow(app: AppState, window: NSWindow, shot: (String, Double) async -> Void) async {
        app.tab = .apps
        await shot("apps-0-start", 0.6)
        Task { await app.apps.load() }
        await shot("apps-1-loading", 0.6)
        for _ in 0..<120 where app.apps.apps.isEmpty { try? await Task.sleep(for: .seconds(1)) }
        await shot("apps-2-list", 2)
        app.apps.selected = Set(app.apps.visibleApps.prefix(3).map(\.id))
        await shot("apps-3-selected", 2)
        // Panels with notes: a browser's profiles, a system extension, an uninstaller of its own.
        for name in ["Google Chrome", "Tailscale", "zoom.us"] {
            guard let found = app.apps.apps.first(where: { $0.name == name }) else { continue }
            app.apps.selected = [found.id]
            await shot("apps-3-panel-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))", 1)
        }
        app.apps.search = "zzzz"
        await shot("apps-4-no-match", 1)
        app.apps.search = ""
        app.apps.selected = []
        app.apps.section = .startup
        await shot("apps-5-startup", 2)
        app.apps.section = .updates
        await app.apps.updates.load()
        await shot("apps-5a-updates", 2)
        app.apps.section = .commandLineTools
        await app.apps.tools.load()
        await shot("apps-5b-command-line-tools", 2)
        app.apps.section = .uninstall
        let sizes: [Int64] = [16_200, 1_220, 1_100, 610, 378, 300, 280, 250, 240, 230, 220, 210, 200, 190, 180]
        let sample = ["Android Studio", "UTM", "Docker", "Figma", "Keynote"] + (6...15).map { "App \($0)" }
        app.apps.lastUninstall = UninstallSummary(
            apps: zip(sample, sizes).map { .init(name: $0, bytes: $1 * 1_000_000, files: 3, trashURL: nil) }, trashURLs: [], failed: [])
        await shot("apps-6-uninstalled", 1.5)
        app.apps.lastUninstall = nil
        // A sheet is a window of its own, so it is drawn alone, as it looks over the app.
        if !app.apps.trashed.apps.isEmpty {
            let content = window.contentView
            window.contentView = NSHostingView(
                rootView: TrashedAppsSheet(model: app.apps.trashed).fixedSize().background(.background).preferredColorScheme(Self.scheme))
            await shot("apps-7-trashed-sheet", 1)
            window.contentView = content
        }
    }

    /// Every Clean screen in order. The scan reads the real disk; cleaning runs in a fake home, so nothing real is removed.
    static func cleanFlow(window: NSWindow, app: AppState, shot: (String, Double) async -> Void) async {
        app.tab = .clean
        await shot("clean-1-first", 3)
        let first = window.contentView
        for (name, dialog) in [
            (
                "clean-1-scope",
                GlassDialog(
                    title: "Scan your whole disk?",
                    message: "Full Disk Access lets the scan include Documents, Desktop and other apps’ data.",
                    primary: ("Allow Full Disk Access", {}), secondary: ("Scan My User Folder Only", {}))
            ),
            (
                "clean-1-access",
                GlassDialog(
                    title: "Allow Full Disk Access",
                    message: "In System Settings, turn on GiveMySpaceBack under Full Disk Access, then come back here.",
                    primary: ("Open System Settings", {}), secondary: ("Not Now", {}))
            ),
        ] {
            window.contentView = NSHostingView(
                rootView: ZStack {
                    CleanView(model: app.clean)
                    dialog
                }.frame(width: 1000, height: 720).windowTint(.clean)
                    .preferredColorScheme(Self.scheme))
            await shot(name, 1)
        }
        window.contentView = first
        let scan = Task { await app.clean.scan() }
        await shot("clean-2-scanning", 4)
        await scan.value
        await shot("clean-3-results", 2)

        guard let world = try? AppWorld() else { return }
        let fake = CleanModel(
            config: world.config, state: world.busyState, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        window.contentView = NSHostingView(
            rootView: CleanView(model: fake).frame(width: 1000, height: 720).windowTint(.clean).preferredColorScheme(Self.scheme))
        await fake.scan()
        fake.selectAll()
        await fake.remove(mode: .delete)
        await shot("clean-4-done", 2)
        fake.selectAll()
        await fake.remove(mode: .delete)
        fake.finish()
        await shot("clean-5-ready-again", 2)
    }
}
