import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct MoreLeftoversTests {
    private func app(_ root: TempDir, name: String, id: String) throws {
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": name]
        try root.mkdir("Applications/\(name).app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/\(name).app/Contents/Info.plist"))
        try root.write("Applications/\(name).app/Contents/MacOS/bin", "b")
    }

    @Test func findsByHostAndGroupPreferencesAutosaveScriptsAndRecentDocuments() throws {
        let root = try TempDir()
        try app(root, name: "Postman", id: "com.postmanlabs.mac")
        let lib = "home/Library"
        try root.write("\(lib)/Preferences/ByHost/com.postmanlabs.mac.0A1B2C3D-1111-2222-3333-444455556666.plist")
        try root.write("\(lib)/Preferences/group.com.postmanlabs.mac.plist")
        try root.write("\(lib)/SyncedPreferences/com.postmanlabs.mac.plist")
        try root.write("\(lib)/Autosave Information/com.postmanlabs.mac/Unsaved.json")
        try root.write("\(lib)/Application Scripts/group.com.postmanlabs.mac/x.scpt")
        try root.write(
            "\(lib)/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.postmanlabs.mac.sfl3"
        )
        try root.write("\(lib)/Logs/DiagnosticReports/Postman-2026-11-01-101010.ips")
        try root.write("\(lib)/Preferences/ByHost/com.postmanlabs.mac.helper.0A1B2C3D.plist")
        try root.write("\(lib)/Logs/DiagnosticReports/PostmanAgent-2026-11-01-101010.ips")

        let found = try #require(
            AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home")).scan(state: FixedSystemState()).first)
        let names = Dictionary(uniqueKeysWithValues: found.leftovers.map { ($0.url.lastPathComponent, $0) })

        #expect(names["com.postmanlabs.mac.0A1B2C3D-1111-2222-3333-444455556666.plist"]?.checkFirst == false)
        #expect(names["group.com.postmanlabs.mac.plist"] != nil)
        #expect(names["com.postmanlabs.mac.plist"] != nil, "synced preferences")
        #expect(names["com.postmanlabs.mac"]?.checkFirst == true, "autosaved documents are the person's work")
        #expect(names["group.com.postmanlabs.mac"]?.checkFirst == true)
        #expect(names["com.postmanlabs.mac.sfl3"]?.checkFirst == false)
        #expect(names["Postman-2026-11-01-101010.ips"]?.checkFirst == true, "a crash report matched by name")
        #expect(names["com.postmanlabs.mac.helper.0A1B2C3D.plist"] == nil, "another bundle id's ByHost file")
        #expect(names["PostmanAgent-2026-11-01-101010.ips"] == nil, "another app's crash report")
    }
}

@Suite struct UninstallRecheckTests {
    @Test func anAppUpdatedSinceTheScanIsNotUninstalled() throws {
        let root = try TempDir()
        func app(version: String) throws {
            let plist: [String: Any] = [
                "CFBundleIdentifier": "com.postmanlabs.mac", "CFBundleExecutable": "bin", "CFBundleName": "Postman",
                "CFBundleShortVersionString": version,
            ]
            try root.mkdir("Applications/Postman.app/Contents/MacOS")
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: root.path("Applications/Postman.app/Contents/Info.plist"))
            try root.write("Applications/Postman.app/Contents/MacOS/bin", "b")
        }
        try app(version: "12.0")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let scanned = try #require(inventory.scan(state: FixedSystemState()).first)
        try app(version: "13.0")

        let outcome = inventory.uninstall(scanned, leftovers: [], state: FixedSystemState())

        #expect(outcome.removed.isEmpty)
        #expect(outcome.failed.first?.reason == "Updated since the scan, scan again")
        #expect(FileManager.default.fileExists(atPath: root.path("Applications/Postman.app").path))
    }
}

@Suite struct UninstallResultTests {
    @Test func aLeftoverGoneBeforeRemovalIsAlreadyGoneNotRefused() throws {
        let root = try TempDir()
        let plist: [String: Any] = ["CFBundleIdentifier": "com.postmanlabs.mac", "CFBundleExecutable": "bin", "CFBundleName": "Postman"]
        try root.mkdir("Applications/Postman.app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/Postman.app/Contents/Info.plist"))
        try root.write("Applications/Postman.app/Contents/MacOS/bin", "b")
        try root.write("home/Library/Caches/com.postmanlabs.mac/x")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        try FileManager.default.removeItem(at: root.path("home/Library/Caches/com.postmanlabs.mac"))

        let outcome = inventory.uninstall(app, leftovers: app.leftovers.map(\.url), state: FixedSystemState())

        #expect(outcome.failed.isEmpty, "\(outcome.failed)")
        #expect(outcome.alreadyGone.map(\.lastPathComponent) == ["com.postmanlabs.mac"])
        #expect(outcome.removed.count == 1, "the app itself")
    }
}

@Suite struct NestedAppsTests {
    @Test func appsInAFolderInsideApplicationsAreListedAndCanBeUninstalled() throws {
        let root = try TempDir()
        let plist: [String: Any] = ["CFBundleIdentifier": "com.adobe.Photoshop", "CFBundleExecutable": "bin", "CFBundleName": "Photoshop"]
        let app = "Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app"
        try root.mkdir("\(app)/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(
            to: root.path("\(app)/Contents/Info.plist"))
        try root.write("\(app)/Contents/MacOS/bin", "b")
        try root.mkdir("Applications/Plain folder/deeper/Hidden.app/Contents")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))

        let apps = inventory.scan(state: FixedSystemState())
        #expect(apps.map(\.name) == ["Adobe Photoshop 2026"], "one folder down, never deeper")

        let outcome = inventory.uninstall(try #require(apps.first), leftovers: [], state: FixedSystemState())
        #expect(outcome.failed.isEmpty, "\(outcome.failed)")
        #expect(!FileManager.default.fileExists(atPath: root.path(app).path))
    }
}

@Suite struct DeclaredGroupsTests {
    private func app(_ root: TempDir, _ name: String, id: String) throws {
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": name]
        try root.mkdir("Applications/\(name).app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/\(name).app/Contents/Info.plist"))
        try root.write("Applications/\(name).app/Contents/MacOS/bin", "b")
    }

    @Test func aGroupTheAppDeclaresIsFoundAndOneAnotherAppDeclaresIsKept() throws {
        let root = try TempDir()
        try app(root, "Zoom", id: "us.zoom.xos")
        try app(root, "Keynote", id: "com.apple.Keynote")
        try app(root, "Pages", id: "com.apple.Pages")
        try root.write("home/Library/Group Containers/BJ4HAAB9B3.ZoomClient3rd/data")
        try root.write("home/Library/Group Containers/74J34U3R6X.com.apple.iWork/data")
        let groups: @Sendable (URL) -> [String] = { url in
            switch url.deletingPathExtension().lastPathComponent {
            case "Zoom": ["BJ4HAAB9B3.ZoomClient3rd"]
            case "Keynote", "Pages": ["74J34U3R6X.com.apple.iWork"]
            default: []
            }
        }
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true, groupsOf: groups)

        let apps = inventory.scan(state: FixedSystemState())
        let zoom = try #require(apps.first { $0.bundleID == "us.zoom.xos" })
        let keynote = try #require(apps.first { $0.bundleID == "com.apple.Keynote" })

        let zoomGroup = zoom.leftovers.first { $0.url.lastPathComponent == "BJ4HAAB9B3.ZoomClient3rd" }
        #expect(zoomGroup?.match == .groupContainer)
        #expect(zoomGroup?.checkFirst == true)
        #expect(!keynote.leftovers.contains { $0.url.lastPathComponent == "74J34U3R6X.com.apple.iWork" }, "Pages declares it too")
    }
}

@Suite struct HomebrewZapTests {
    @Test func pathsHomebrewListsForTheAppsCaskAreReviewLeftovers() throws {
        let root = try TempDir()
        let plist: [String: Any] = ["CFBundleIdentifier": "com.mitchellh.ghostty", "CFBundleExecutable": "bin", "CFBundleName": "Ghostty"]
        try root.mkdir("Applications/Ghostty.app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/Ghostty.app/Contents/Info.plist"))
        try root.write("Applications/Ghostty.app/Contents/MacOS/bin", "b")
        try root.write("home/.config/ghostty/config", "theme")
        try root.write("home/Library/Caches/com.mitchellh.ghostty/x", "c")
        try root.write("home/.cache/other-tool/x", "o")
        let info = """
            {"casks": [{"token": "ghostty", "artifacts": [
              {"app": ["Ghostty.app"]},
              {"zap": [{"trash": ["~/.config/ghostty", "~/.cache/ghost*", "~/Library/Caches/com.mitchellh.ghostty", "/etc/hosts", "~/../escape"]}]}
            ]}]}
            """
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            homebrewInfo: { info })

        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        let config = app.leftovers.first { $0.url.lastPathComponent == "ghostty" }

        #expect(config?.match == .homebrew)
        #expect(config?.checkFirst == true)
        #expect(app.leftovers.filter { $0.url.lastPathComponent == "com.mitchellh.ghostty" }.count == 1, "listed once, by bundle id")
        #expect(!app.leftovers.contains { $0.url.path.contains("other-tool") || $0.url.path.contains("hosts") })
    }
}

@Suite struct NativeMessagingTests {
    @Test func aBrowserBridgeWhoseProgramIsInTheAppIsItsLeftover() throws {
        let root = try TempDir()
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.Pass", "CFBundleExecutable": "bin", "CFBundleName": "Pass"]
        try root.mkdir("Applications/Pass.app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/Pass.app/Contents/Info.plist"))
        try root.write("Applications/Pass.app/Contents/MacOS/bin", "b")
        let app = root.path("Applications/Pass.app").path
        try root.write(
            "home/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.example.pass.json",
            #"{"name": "com.example.pass", "path": "\#(app)/Contents/MacOS/bridge", "type": "stdio"}"#)
        try root.write(
            "home/Library/Application Support/Mozilla/NativeMessagingHosts/com.example.pass.json",
            #"{"name": "com.example.pass", "path": "\#(app)/Contents/MacOS/bridge"}"#)
        try root.write(
            "home/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.other.json",
            #"{"name": "com.other", "path": "/Applications/Other.app/Contents/MacOS/x"}"#)
        let inventory = AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true)

        let scanned = try #require(inventory.scan(state: FixedSystemState()).first)
        let bridges = scanned.leftovers.filter { $0.match == .browserBridge }

        #expect(bridges.map(\.url.lastPathComponent) == ["com.example.pass.json", "com.example.pass.json"])
        #expect(bridges.allSatisfy { !$0.checkFirst }, "its program is inside the app")
    }
}
