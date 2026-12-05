import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct EmbeddedHelpersTests {
    private func bundle(_ relative: String, id: String, in root: TempDir) throws {
        try root.mkdir("\(relative)/Contents")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": "x"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("\(relative)/Contents/Info.plist"))
    }

    @Test func dataOfHelpersInsideTheAppGoesWithIt() throws {
        let root = try TempDir()
        let app = "Applications/Foo.app"
        try bundle(app, id: "com.example.foo", in: root)
        try bundle("\(app)/Contents/Library/LoginItems/Foo Helper.app", id: "com.example.foohelper", in: root)
        try bundle("\(app)/Contents/XPCServices/Fetch.xpc", id: "com.example.foo.fetch", in: root)
        try bundle("\(app)/Contents/PlugIns/Widget.appex", id: "com.example.foo.widget", in: root)
        try bundle(
            "\(app)/Contents/Frameworks/Sparkle.framework/Versions/A/Resources/Updater.app", id: "org.sparkle-project.Sparkle.Updater",
            in: root)
        try bundle("\(app)/Contents/Library/LoginItems/Apple.app", id: "com.apple.something", in: root)
        try root.write("home/Library/Containers/com.example.foohelper/Data/x")
        try root.write("home/Library/Preferences/com.example.foo.fetch.plist")
        try root.write("home/Library/Application Scripts/com.example.foo.widget/x")
        try root.write("home/Library/Caches/org.sparkle-project.Sparkle.Updater/x")
        try root.write("home/Library/Preferences/com.apple.something.plist")
        try root.write("home/Library/Containers/com.example.bar/Data/x")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")))

        let found = try #require(inventory.scan(state: FixedSystemState()).first)
        let helpers = found.leftovers.filter { $0.match == .embedded }

        #expect(
            Set(helpers.map(\.url.lastPathComponent))
                == ["com.example.foohelper", "com.example.foo.fetch.plist", "com.example.foo.widget"])
        #expect(helpers.first { $0.url.lastPathComponent == "com.example.foohelper" }?.checkFirst == true, "a sandbox holds data")
        #expect(
            !found.leftovers.contains { $0.url.lastPathComponent.hasPrefix("org.sparkle-project") },
            "a shared framework's helper is used by every app that ships it")
        #expect(!found.leftovers.contains { $0.url.lastPathComponent.hasPrefix("com.apple.") })
        #expect(!found.leftovers.contains { $0.url.lastPathComponent == "com.example.bar" })
    }
}
