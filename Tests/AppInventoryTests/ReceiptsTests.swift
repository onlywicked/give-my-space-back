import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite(.serialized) struct ReceiptsTests {
    /// A receipt the way the installer writes one: its plist and a bill of materials made by `mkbom` from `files`.
    private func receipt(_ id: String, prefix: String, files: [String], in root: TempDir) throws {
        let staging = try TempDir()
        for file in files { try staging.write(file) }
        let folder = "sys/private/var/db/receipts"
        try root.mkdir(folder)
        let made = try #require(ProcessRunner.run("/usr/bin/mkbom", [staging.url.path, root.path("\(folder)/\(id).bom").path]))
        #expect(made.status == 0)
        let plist: [String: Any] = ["PackageIdentifier": id, "InstallPrefixPath": prefix, "PackageVersion": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("\(folder)/\(id).plist"))
    }

    private func world() throws -> (root: TempDir, inventory: AppInventory) {
        let root = try TempDir()
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.foo", "CFBundleExecutable": "bin", "CFBundleName": "Foo Tool"]
        try root.mkdir("sys/Applications/Foo Tool.app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("sys/Applications/Foo Tool.app/Contents/Info.plist"))
        try root.write("sys/Applications/Foo Tool.app/Contents/MacOS/bin")
        try receipt("com.example.foo.pkg", prefix: "Applications", files: ["Foo Tool.app/Contents/MacOS/bin"], in: root)
        try receipt(
            "com.example.foo.driver", prefix: "/",
            files: ["Applications/Foo Tool.app/Contents/Info.plist", "Library/Audio/Plug-Ins/HAL/Foo.driver/x"], in: root)
        try receipt("com.apple.pkg.FooTool", prefix: "Applications", files: ["Foo Tool.app/Contents/MacOS/bin"], in: root)
        try receipt("com.example.other", prefix: "Applications", files: ["Other.app/Contents/MacOS/bin"], in: root)
        try root.mkdir("home")
        let inventory = AppInventory(
            applicationFolders: [root.path("sys/Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")), systemRoot: root.path("sys"),
            adminShell: HelperShell(root: root.path("sys"), home: root.path("home")))
        return (root, inventory)
    }

    @Test func receiptsThatListTheAppAreLeftovers() throws {
        let (root, inventory) = try world()
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        let receipts = app.leftovers.filter { $0.match == .receipt }

        #expect(Set(receipts.map(\.url.lastPathComponent)) == ["com.example.foo.pkg.plist", "com.example.foo.driver.plist"])
        #expect(receipts.allSatisfy { $0.needsPassword })
        #expect(receipts.first { $0.url.lastPathComponent == "com.example.foo.pkg.plist" }?.checkFirst == false)
        #expect(
            receipts.first { $0.url.lastPathComponent == "com.example.foo.driver.plist" }?.checkFirst == true,
            "it also installed files outside the app, which stay; forgetting it is a choice")
        #expect(receipts.allSatisfy { $0.bytes > 0 })
        withExtendedLifetime(root) {}
    }

    @Test func uninstallMovesTheReceiptAndItsFileListToTheTrash() throws {
        let (root, inventory) = try world()
        let app = try #require(inventory.scan(state: FixedSystemState()).first)

        let outcome = inventory.uninstall(app, leftovers: app.leftovers.map(\.url), state: FixedSystemState())

        #expect(outcome.failed.isEmpty, "\(outcome.failed)")
        let receipts = root.path("sys/private/var/db/receipts")
        let left = Set((try? FileManager.default.contentsOfDirectory(atPath: receipts.path)) ?? [])
        #expect(
            left == ["com.apple.pkg.FooTool.plist", "com.apple.pkg.FooTool.bom", "com.example.other.plist", "com.example.other.bom"],
            "both files of each receipt went, and no other receipt")
        #expect(FileManager.default.fileExists(atPath: root.path("home/.Trash/com.example.foo.pkg.bom").path))
    }

    @Test func noSystemRootReadsNoReceipts() throws {
        let (root, _) = try world()
        let inventory = AppInventory(applicationFolders: [root.path("sys/Applications")], home: root.path("home"), fullDiskAccess: true)
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        #expect(!app.leftovers.contains { $0.match == .receipt })
    }
}
