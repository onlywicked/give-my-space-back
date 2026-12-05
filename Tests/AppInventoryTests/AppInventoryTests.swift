import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@discardableResult
private func makeApp(_ dir: TempDir, _ path: String, id: String, version: String = "1.0", binary: Int = 20_000) throws -> URL {
    let plist: [String: Any] = [
        "CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleShortVersionString": version,
        "CFBundleName": URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try dir.mkdir("\(path)/Contents/MacOS")
    try data.write(to: dir.path("\(path)/Contents/Info.plist"))
    try dir.write("\(path)/Contents/MacOS/bin", String(repeating: "b", count: binary))
    return dir.path(path)
}

@Suite(.serialized) struct AppsTests {
    @Test func inventoryListsAppsWithLeftovers() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac", version: "12.27.5")
        try makeApp(root, "Applications/Other.app", id: "com.example.other")
        try root.write("home/Library/Application Support/Postman/data.db", String(repeating: "p", count: 30_000))
        try root.write("home/Library/Caches/com.postmanlabs.mac/x", String(repeating: "c", count: 10_000))
        try root.write("home/Library/Preferences/com.postmanlabs.mac.plist")
        try root.write("home/Library/Saved Application State/com.postmanlabs.mac.savedState/s")
        try root.write("home/Library/Caches/com.postmanlabs.mac.helper/should-not-match")

        let apps = AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home")).scan(state: FixedSystemState())

        let postman = try #require(apps.first { $0.bundleID == "com.postmanlabs.mac" })
        #expect(postman.name == "Postman")
        #expect(postman.version == "12.27.5")
        #expect(postman.appBytes >= 20_000)
        #expect(
            Set(postman.leftovers.map(\.url.lastPathComponent)) == [
                "Postman", "com.postmanlabs.mac", "com.postmanlabs.mac.plist", "com.postmanlabs.mac.savedState",
            ])
        #expect(postman.leftoverBytes >= 40_000)
        #expect(apps.count == 2)
    }

    @Test func lastUsedComesFromTheExecutableAccessTime() throws {
        let root = try TempDir()
        let app = try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        let launched = Date().addingTimeInterval(-10 * 86_400)
        var times = [
            timespec(tv_sec: Int(launched.timeIntervalSince1970), tv_nsec: 0),
            timespec(tv_sec: Int(launched.timeIntervalSince1970) - 86_400 * 30, tv_nsec: 0),
        ]
        #expect(utimensat(AT_FDCWD, app.appendingPathComponent("Contents/MacOS/bin").path, &times, 0) == 0)

        let found = try #require(
            AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home")).scan(state: FixedSystemState()).first)

        let used = try #require(found.lastUsed)
        #expect(abs(used.timeIntervalSince(launched)) < 2)
    }

    @Test func invalidBundleIDsNeverReachLibraryFolders() throws {
        let root = try TempDir()
        try root.write("home/Library/Caches/keep.txt")
        try root.write("home/Library/Application Support/keep.txt")
        try root.write("home/Documents/notes.txt")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))

        for id in ["", "../../Documents", "com.example/../../Documents", "nodots", "com.example.", ".hidden", "com..example"] {
            #expect(inventory.leftovers(bundleID: id, name: "Example App").isEmpty, "bundle id \"\(id)\"")
        }
        #expect(inventory.leftovers(bundleID: "com.example.app", name: "../../Documents").isEmpty, "a name is never a path")
    }

    @Test func nameMatchesAndContainersAreCheckFirst() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Thunderbird.app", id: "org.mozilla.thunderbird")
        try root.write("home/Library/Application Support/Thunderbird/profiles.ini")
        try root.write("home/Library/Containers/org.mozilla.thunderbird/Data/x")
        try root.write("home/Library/Caches/org.mozilla.thunderbird/x")

        let app = try #require(
            AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true)
                .scan(state: FixedSystemState()).first)

        let byName = Dictionary(
            uniqueKeysWithValues: app.leftovers.map {
                ($0.url.lastPathComponent + "|" + $0.url.deletingLastPathComponent().lastPathComponent, $0)
            })
        #expect(byName["Thunderbird|Application Support"]?.checkFirst == true, "may be shared with other editions")
        #expect(byName["org.mozilla.thunderbird|Containers"]?.checkFirst == true, "may hold the only copy of data")
        #expect(byName["org.mozilla.thunderbird|Caches"]?.checkFirst == false)
        #expect(byName["Thunderbird|Application Support"]?.match == .name, "found by name only")
        #expect(byName["org.mozilla.thunderbird|Caches"]?.match == .bundleID)
    }

    @Test func groupContainersAreFoundAsCheckFirst() throws {
        let root = try TempDir()
        try root.write("home/Library/Group Containers/2BUA8C4S2C.com.1password/data.sqlite")
        try root.write("home/Library/Group Containers/group.com.1password/x")
        try root.write("home/Library/Group Containers/2BUA8C4S2C.com.1password.other/x")
        try root.write("home/Library/Group Containers/notateam.com.1password/x")
        let inventory = AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true)

        let found = inventory.leftovers(bundleID: "com.1password", name: "1Password").filter {
            $0.url.deletingLastPathComponent().lastPathComponent == "Group Containers"
        }

        #expect(Set(found.map(\.url.lastPathComponent)) == ["2BUA8C4S2C.com.1password", "group.com.1password"])
        #expect(found.allSatisfy { $0.checkFirst }, "other apps from the same developer can share a group container")
        #expect(found.allSatisfy { $0.match == .groupContainer })
    }

    @Test func withoutDiskAccessGuardedFoldersAreNeverReadButFlagged() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/OneDrive.app", id: "com.microsoft.OneDrive-mac")
        try root.write("home/Library/Containers/com.microsoft.OneDrive-mac/Data/x")
        try root.write("home/Library/Group Containers/UBF8T346G9.com.microsoft.OneDrive-mac/x")
        try root.write("home/Library/Caches/com.microsoft.OneDrive-mac/x")

        let app = try #require(
            AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: false)
                .scan(state: FixedSystemState()).first)

        #expect(app.leftovers.map { $0.url.deletingLastPathComponent().lastPathComponent } == ["Caches"])
        #expect(app.needsDiskAccess, "the app says more may be left behind")
        #expect(app.lockedPlaces == 2, "its container and its group containers")
    }

    @Test func uninstallRemovesOnlyChosenLeftovers() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        try root.write("home/Library/Caches/com.postmanlabs.mac/x")
        try root.write("home/Library/Preferences/com.postmanlabs.mac.plist")
        try root.write("home/Documents/notes.txt")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        let cache = root.path("home/Library/Caches/com.postmanlabs.mac")

        let outcome = inventory.uninstall(app, leftovers: [cache, root.path("home/Documents")], state: FixedSystemState())

        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/Preferences/com.postmanlabs.mac.plist").path), "not chosen")
        #expect(FileManager.default.fileExists(atPath: root.path("home/Documents/notes.txt").path), "not a leftover of this app")
        #expect(outcome.failed.contains { $0.path.hasSuffix("/Documents") })
    }

    @Test func appsSharingABundleIDKeepTheirLeftovers() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Foo.app", id: "com.example.foo")
        try makeApp(root, "home/Applications/Foo.app", id: "com.example.foo")
        try root.write("home/Library/Preferences/com.example.foo.plist")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications"), root.path("home/Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let apps = inventory.scan(state: FixedSystemState())
        #expect(apps.count == 2)
        #expect(apps.allSatisfy { $0.sharesBundleID })
        let first = try #require(apps.first)

        let outcome = inventory.uninstall(first, leftovers: first.leftovers.map(\.url), state: FixedSystemState())

        #expect(outcome.removed.count == 1)
        #expect(
            outcome.removed.first?.hasSuffix(first.url.path.components(separatedBy: "/gmsb-test-").last ?? "-") == true,
            "only the app bundle")
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/Preferences/com.example.foo.plist").path))
    }

    @Test func symlinkedAppsAreNotListed() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Real.app", id: "com.example.real")
        let system = try makeApp(root, "System/Applications/Safari.app", id: "com.apple.Safari")
        try FileManager.default.createSymbolicLink(at: root.path("Applications/Safari.app"), withDestinationURL: system)

        let apps = AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home")).scan(state: FixedSystemState())

        #expect(apps.map(\.name) == ["Real"], "a link into the system volume is not an app we can uninstall")
    }

    @Test func runningAppIsMarked() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")

        let apps = AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home"))
            .scan(state: FixedSystemState(bundleIDs: ["com.postmanlabs.mac"]))

        #expect(apps.first?.isRunning == true)
    }

    @Test func uninstallMovesAppAndLeftovers() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        try root.write("home/Library/Caches/com.postmanlabs.mac/x")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)

        let outcome = inventory.uninstall(app, leftovers: app.leftovers.map(\.url), state: FixedSystemState())

        #expect(outcome.removed.count == 2, "\(outcome.failed)")
        #expect(!FileManager.default.fileExists(atPath: root.path("Applications/Postman.app").path))
        #expect(!FileManager.default.fileExists(atPath: root.path("home/Library/Caches/com.postmanlabs.mac").path))
    }

    @Test func clearDataKeepsTheAppAndRemovesChosenFiles() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        try root.write("home/Library/Caches/com.postmanlabs.mac/x")
        try root.write("home/Library/Preferences/com.postmanlabs.mac.plist")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        let cache = root.path("home/Library/Caches/com.postmanlabs.mac")

        let outcome = inventory.clearData(of: app, leftovers: [cache, root.path("Applications/Postman.app")], state: FixedSystemState())

        #expect(outcome.removed == [cache.path])
        #expect(FileManager.default.fileExists(atPath: root.path("Applications/Postman.app").path), "the app stays")
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/Preferences/com.postmanlabs.mac.plist").path))
        #expect(outcome.failed.contains { $0.path.hasSuffix("Postman.app") }, "the app is not one of its leftovers")
    }

    @Test func clearDataRefusesRunningApp() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        try root.write("home/Library/Caches/com.postmanlabs.mac/x")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)

        let outcome = inventory.clearData(
            of: app, leftovers: app.leftovers.map(\.url), state: FixedSystemState(bundleIDs: ["com.postmanlabs.mac"]))

        #expect(outcome.removed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/Caches/com.postmanlabs.mac").path))
    }

    @Test func runningLaunchAgentsAreTheOnesWithAProcess() {
        let output = """
            PID\tStatus\tLabel
            16427\t0\tcom.ollama.ollama
            -\t0\tcom.google.keystone.agent
            812\t-9\tus.zoom.updater

            """
        #expect(StartupItems.runningLabels(launchctlList: output) == ["com.ollama.ollama", "us.zoom.updater"])
    }

    @Test func uninstallRefusesRunningApp() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)

        let outcome = inventory.uninstall(app, leftovers: [], state: FixedSystemState(bundleIDs: ["com.postmanlabs.mac"]))

        #expect(outcome.removed.isEmpty)
        #expect(outcome.failed.first?.reason.contains("running") == true)
        #expect(FileManager.default.fileExists(atPath: root.path("Applications/Postman.app").path))
    }

    @Test func uninstallRefusesAppOutsideApplicationFolders() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        let elsewhere = try makeApp(root, "Elsewhere/Thing.app", id: "com.example.thing")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let fake = InstalledApp(
            url: elsewhere, name: "Thing", bundleID: "com.example.thing", version: "1", appBytes: 1, lastUsed: nil, leftovers: [],
            isRunning: false)

        let outcome = inventory.uninstall(fake, leftovers: [], state: FixedSystemState())

        #expect(outcome.removed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    @Test func appleAndLinkedStartupItemsAreNeverRemoved() throws {
        let root = try TempDir()
        try root.mkdir("home/Library/LaunchAgents")
        let apple: [String: Any] = ["Label": "com.apple.example", "Program": "/usr/bin/true"]
        try PropertyListSerialization.data(fromPropertyList: apple, format: .xml, options: 0)
            .write(to: root.path("home/Library/LaunchAgents/com.apple.example.plist"))
        let real = try root.write("elsewhere/com.example.linked.plist", "<plist/>")
        try FileManager.default.createSymbolicLink(
            at: root.path("home/Library/LaunchAgents/com.example.linked.plist"), withDestinationURL: real)
        let startup = StartupItems(home: root.path("home"), trash: .folder(root.path("Trash")), systemFolders: [])

        for item in startup.list() {
            #expect(throws: (any Error).self, "\(item.label)") { try startup.remove(item) }
        }
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/LaunchAgents/com.apple.example.plist").path))
        #expect(FileManager.default.fileExists(atPath: real.path), "a link's target is never touched")
    }

    @Test func startupItemsDetectBrokenPrograms() throws {
        let root = try TempDir()
        try root.write("bin/tool", "#!/bin/sh")
        let ok: [String: Any] = ["Label": "com.example.ok", "ProgramArguments": [root.path("bin/tool").path, "--run"]]
        let broken: [String: Any] = ["Label": "com.example.gone", "Program": root.path("bin/missing").path]
        try root.mkdir("home/Library/LaunchAgents")
        try PropertyListSerialization.data(fromPropertyList: ok, format: .xml, options: 0).write(
            to: root.path("home/Library/LaunchAgents/com.example.ok.plist"))
        try PropertyListSerialization.data(fromPropertyList: broken, format: .xml, options: 0).write(
            to: root.path("home/Library/LaunchAgents/com.example.gone.plist"))
        try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .xml, options: 0).write(
            to: root.path("home/Library/LaunchAgents/com.example.empty.plist"))

        let items = StartupItems(home: root.path("home"), trash: .folder(root.path("Trash")), systemFolders: []).list()

        #expect(items.map(\.label).sorted() == ["com.example.empty", "com.example.gone", "com.example.ok"])
        #expect(items.first { $0.label == "com.example.empty" }?.isBroken == true, "an empty agent starts nothing")
        #expect(items.first { $0.label == "com.example.gone" }?.isBroken == true)
        #expect(items.first { $0.label == "com.example.ok" }?.isBroken == false)
        #expect(items.first { $0.label == "com.example.ok" }?.program == root.path("bin/tool").path)
    }
}

@Suite struct UninstallTrashTests {
    @Test func uninstallMovesBundleAndLeftoversToTrash() throws {
        let root = try TempDir()
        try makeApp(root, "Applications/Postman.app", id: "com.postmanlabs.mac")
        try root.write("home/Library/Caches/com.postmanlabs.mac/x")
        let trash = try root.mkdir("Trash")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true, trash: .folder(trash))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)

        let outcome = inventory.uninstall(app, leftovers: app.leftovers.map(\.url), state: FixedSystemState())

        #expect(!FileManager.default.fileExists(atPath: root.path("Applications/Postman.app").path))
        #expect(!FileManager.default.fileExists(atPath: root.path("home/Library/Caches/com.postmanlabs.mac").path))
        #expect(outcome.trashURLs.count == outcome.removed.count && outcome.removed.count == 2)
        #expect(outcome.trashURLs.allSatisfy { $0.hasPrefix(trash.path) && FileManager.default.fileExists(atPath: $0) })
    }

    @Test func startupItemsForEveryoneAreListedApart() throws {
        let root = try TempDir()
        try root.mkdir("home/Library/LaunchAgents")
        try root.mkdir("Library/LaunchDaemons")
        let mine: [String: Any] = ["Label": "com.example.mine", "Program": "/usr/bin/true"]
        let shared: [String: Any] = ["Label": "com.adobe.updater", "Program": "/usr/bin/true"]
        try PropertyListSerialization.data(fromPropertyList: mine, format: .xml, options: 0)
            .write(to: root.path("home/Library/LaunchAgents/com.example.mine.plist"))
        try PropertyListSerialization.data(fromPropertyList: shared, format: .xml, options: 0)
            .write(to: root.path("Library/LaunchDaemons/com.adobe.updater.plist"))
        let startup = StartupItems(
            home: root.path("home"), trash: .folder(root.path("Trash")), systemFolders: [root.path("Library/LaunchDaemons")])

        let items = startup.list()

        #expect(items.first { $0.label == "com.example.mine" }?.forEveryone == false)
        #expect(items.first { $0.label == "com.adobe.updater" }?.forEveryone == true)
    }

    @Test func removingStartupItemsForEveryoneStopsThemAndMovesThemToThePersonsTrash() throws {
        let root = try TempDir()
        try root.mkdir("Library/LaunchDaemons")
        try root.mkdir("home")
        let plist = root.path("Library/LaunchDaemons/com.adobe.updater.plist")
        try PropertyListSerialization.data(
            fromPropertyList: ["Label": "com.adobe.updater", "Program": "/usr/bin/true"] as [String: Any], format: .xml, options: 0
        ).write(to: plist)
        let startup = StartupItems(
            home: root.path("home"), trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")),
            systemFolders: [root.path("Library/LaunchDaemons")])
        let item = try #require(startup.list().first)
        let shell = HelperShell(root: root.url, home: root.path("home"))

        try startup.removeForEveryone([item], shell: shell)

        #expect(shell.commands.first?.last?.hasSuffix("LaunchDaemons/com.adobe.updater.plist") == true, "through the helper")
        #expect(!FileManager.default.fileExists(atPath: plist.path))
        #expect(FileManager.default.fileExists(atPath: root.path("home/.Trash/com.adobe.updater.plist").path))
        let apple = StartupItem(label: "com.apple.something", plist: plist, program: nil, isBroken: false, forEveryone: true)
        #expect(throws: (any Error).self) { try startup.removeForEveryone([apple], shell: shell) }
        #expect(shell.runs == 1, "a refused item never reaches the password prompt")
    }
}
