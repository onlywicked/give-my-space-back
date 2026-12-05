import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

private func makeApp(_ dir: TempDir, _ name: String, id: String, bytes: Int) throws {
    let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": name]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try dir.mkdir("Applications/\(name).app/Contents/MacOS")
    try data.write(to: dir.path("Applications/\(name).app/Contents/Info.plist"))
    try dir.write("Applications/\(name).app/Contents/MacOS/bin", String(repeating: "b", count: bytes))
}

@MainActor @Suite(.serialized) struct AppsModelTests {
    private func model(_ root: TempDir) -> AppsModel {
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        return AppsModel(
            inventory: inventory, startup: StartupItems(home: root.path("home"), trash: .folder(root.path("Trash")), systemFolders: []),
            state: { FixedSystemState() })
    }

    @Test func sortsByLeastUsedLargestOrName() async throws {
        let root = try TempDir()
        try makeApp(root, "Zed", id: "dev.zed.Zed", bytes: 90_000)
        try makeApp(root, "Arc", id: "company.thebrowser.Browser", bytes: 10_000)
        let model = model(root)
        await model.load()

        model.sort = .largest
        #expect(model.visibleApps.map(\.name) == ["Zed", "Arc"])
        model.sort = .name
        #expect(model.visibleApps.map(\.name) == ["Arc", "Zed"])
    }

    @Test func uninstallRemembersEachAppForTheSummary() async throws {
        let root = try TempDir()
        try makeApp(root, "Zed", id: "dev.zed.Zed", bytes: 90_000)
        try root.write("home/Library/Caches/dev.zed.Zed/x", String(repeating: "c", count: 5_000))
        let model = model(root)
        await model.load()
        model.selected = Set(model.apps.map(\.id))

        await model.uninstallSelected()

        let summary = try #require(model.lastUninstall)
        #expect(summary.apps.map(\.name) == ["Zed"])
        #expect(summary.apps.first?.files == 1, "one leftover went with it")
        #expect(summary.bytes >= 95_000)
        #expect(model.apps.isEmpty)
    }

    @Test func securityAppsAreLeftToTheirOwnUninstaller() async throws {
        let root = try TempDir()
        try makeApp(root, "Falcon", id: "com.crowdstrike.falcon.App", bytes: 1_000)
        try makeApp(root, "Jamf Self Service", id: "com.example.selfservice", bytes: 1_000)
        try makeApp(root, "Zed", id: "dev.zed.Zed", bytes: 1_000)
        let model = model(root)
        await model.load()
        #expect(model.apps.filter(\.vendorOnly).map(\.name).sorted() == ["Falcon", "Jamf Self Service"])

        model.selected = Set(model.apps.map(\.id))
        await model.uninstallSelected()

        #expect(model.apps.map(\.name).sorted() == ["Falcon", "Jamf Self Service"], "only Zed went")
        let falcon = try #require(model.apps.first { $0.name == "Falcon" })
        let outcome = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash"))
        ).uninstall(falcon, leftovers: [], state: FixedSystemState())
        #expect(outcome.appTrashURL == nil)
        #expect(outcome.failed.first?.reason == "Use its maker’s own uninstaller")
    }

    @Test func clearDataKeepsTheApp() async throws {
        let root = try TempDir()
        try makeApp(root, "Zed", id: "dev.zed.Zed", bytes: 1_000)
        try root.write("home/Library/Caches/dev.zed.Zed/x")
        let model = model(root)
        await model.load()
        model.selected = Set(model.apps.map(\.id))

        await model.clearDataSelected()

        #expect(model.apps.map(\.name) == ["Zed"])
        #expect(model.apps.first?.leftovers.isEmpty == true)
        #expect(!FileManager.default.fileExists(atPath: root.path("home/Library/Caches/dev.zed.Zed").path))
    }

    @Test func removesEverySelectedStartupItem() async throws {
        let root = try TempDir()
        for label in ["com.example.one", "com.example.two"] {
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["Label": label, "Program": "/usr/bin/true"], format: .xml, options: 0)
            try root.mkdir("home/Library/LaunchAgents")
            try plist.write(to: root.path("home/Library/LaunchAgents/\(label).plist"))
        }
        let model = model(root)
        await model.load()
        model.selectedStartup = Set(model.startupItems.map(\.id))

        let problem = await model.removeSelectedStartup()

        #expect(problem == nil)
        #expect(model.startupItems.isEmpty)
        #expect(model.selectedStartup.isEmpty)
    }

    @Test func startupSearchMatchesLabelOrProgram() async throws {
        let root = try TempDir()
        try root.mkdir("home/Library/LaunchAgents")
        for (label, program) in [("com.zoom.updater", "/Applications/zoom.us.app/Contents/updater"), ("com.example.sync", "/usr/bin/true")]
        {
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["Label": label, "Program": program], format: .xml, options: 0)
            try plist.write(to: root.path("home/Library/LaunchAgents/\(label).plist"))
        }
        let model = model(root)
        await model.load()

        model.startupSearch = "ZOOM"
        #expect(model.visibleStartupItems.map(\.label) == ["com.zoom.updater"])
        model.startupSearch = "usr/bin"
        #expect(model.visibleStartupItems.map(\.label) == ["com.example.sync"])
        model.startupSearch = ""
        #expect(model.visibleStartupItems.count == 2)
    }

    @Test func appsAreFoundOnlyWhenAsked() async throws {
        let root = try TempDir()
        try makeApp(root, "Editor", id: "com.example.editor", bytes: 10)
        let model = model(root)
        #expect(!model.hasLoaded)
        #expect(model.apps.isEmpty)

        await model.load()

        #expect(model.hasLoaded)
        #expect(model.apps.map(\.name) == ["Editor"])
    }

    @Test func everySizeOfAnAppIsWhatUninstallingItFrees() async throws {
        let root = try TempDir()
        try makeApp(root, "Editor", id: "com.example.editor", bytes: 40_000)
        try root.write("home/Library/Caches/com.example.editor/x", String(repeating: "c", count: 20_000))
        try root.write("home/Library/Containers/com.example.editor/Data/x", String(repeating: "d", count: 60_000))
        let model = model(root)
        await model.load()
        let app = try #require(model.apps.first)

        let container = try #require(app.leftovers.first { $0.checkFirst })
        #expect(!model.isChosen(container), "data the app may still need is not chosen by default")
        #expect(model.uninstallBytes(app) == app.appBytes + app.leftovers.filter { !$0.checkFirst }.reduce(0) { $0 + $1.bytes })
        #expect(model.totalBytes == model.uninstallBytes(app), "the header adds up the rows")
        model.selected = [app.id]
        #expect(model.selectedBytes == model.uninstallBytes(app), "the footer says the same as the row")
    }

    @Test func startupItemsReadAsTheAppOrProgramTheyStart() {
        let chrome = StartupItem(
            label: "com.google.keystone.agent", plist: URL(fileURLWithPath: "/tmp/a.plist"),
            program: "/Applications/Google Chrome.app/Contents/Helpers/updater", isBroken: false)
        let tool = StartupItem(
            label: "dev.example-nowhere.SyncHelper.wake", plist: URL(fileURLWithPath: "/tmp/b.plist"),
            program: "/Users/someone/Library/SyncHelper/SyncHelper", isBroken: false)
        let ollama = StartupItem(
            label: "sh.brew.ollama", plist: URL(fileURLWithPath: "/tmp/c.plist"), program: "/opt/homebrew/bin/ollama", isBroken: false)

        #expect(chrome.name == "Google Chrome")
        #expect(chrome.summary == "com.google.keystone.agent", "the label tells items of one app apart")
        #expect(tool.name == "Sync Helper", "a program's name is split into words")
        #expect(ollama.name == "Ollama")
    }
}

@MainActor @Suite(.serialized) struct AppFilterTests {
    @Test func homebrewExternalAndOutdatedFiltersShowTheirApps() async throws {
        let root = try TempDir()
        func app(_ folder: String, _ name: String, id: String, version: String) throws {
            let plist: [String: Any] = [
                "CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": name, "CFBundleShortVersionString": version,
            ]
            try root.mkdir("\(folder)/\(name).app/Contents/MacOS")
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: root.path("\(folder)/\(name).app/Contents/Info.plist"))
            try root.write("\(folder)/\(name).app/Contents/MacOS/bin", "b")
        }
        try app("Applications", "IINA", id: "com.colliderli.iina", version: "1.4.0")
        try app("Applications", "Zed", id: "dev.zed.Zed", version: "1.0")
        try app("External/Applications", "Blender", id: "org.blenderfoundation.blender", version: "4.0")
        let info = #"{"casks": [{"token": "iina", "version": "1.5.1", "artifacts": [{"app": ["IINA.app"]}]}]}"#
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], externalFolders: [root.path("External/Applications")],
            home: root.path("home"), fullDiskAccess: true, homebrewInfo: { info })
        let updates = AppUpdatesModel(
            source: AppUpdates(
                applicationFolders: [root.path("Applications")], locate: { _ in "/b/brew" },
                run: { command in command.contains("info") ? (0, info) : (0, "") }, fetch: { _ in nil }),
            defaults: try #require(UserDefaults(suiteName: "gmsb-test-\(UUID().uuidString)")), running: { [] })
        let model = AppsModel(
            inventory: inventory, startup: StartupItems(home: root.path("home"), trash: .folder(root.path("Trash")), systemFolders: []),
            updates: updates, state: { FixedSystemState() })
        await model.load()

        model.filter = .homebrew
        #expect(model.visibleApps.map(\.name) == ["IINA"])
        model.filter = .external
        #expect(model.visibleApps.map(\.name) == ["Blender"])
        model.filter = .outdated
        await model.updates.load()
        #expect(model.visibleApps.map(\.name) == ["IINA"])
        model.filter = .all
        #expect(model.visibleApps.count == 3)
    }
}
