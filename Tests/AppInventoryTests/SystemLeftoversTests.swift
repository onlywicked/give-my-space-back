import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite(.serialized) struct SystemLeftoversTests {
    private func world() throws -> (root: TempDir, inventory: AppInventory, shell: HelperShell) {
        let root = try TempDir()
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.foo", "CFBundleExecutable": "bin", "CFBundleName": "Foo Tool"]
        try root.mkdir("sys/Applications/Foo Tool.app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("sys/Applications/Foo Tool.app/Contents/Info.plist"))
        try root.write("sys/Applications/Foo Tool.app/Contents/MacOS/bin")
        try root.write("sys/Library/LaunchDaemons/com.example.foo.helper.plist")
        try root.write("sys/Library/LaunchDaemons/com.example.foobar.plist")
        try root.write("sys/Library/PrivilegedHelperTools/com.example.foo.helper")
        try root.write("sys/Library/Application Support/Foo Tool/data")
        try root.write("sys/Library/Preferences/com.example.foo.plist")
        try root.mkdir("home")
        let shell = HelperShell(root: root.path("sys"), home: root.path("home"))
        let inventory = AppInventory(
            applicationFolders: [root.path("sys/Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")), systemRoot: root.path("sys"),
            adminShell: shell)
        return (root, inventory, shell)
    }

    @Test func systemLeftoversAreFoundByBundleIDAndByNameAsReview() throws {
        let (root, inventory, _) = try world()
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        let system = app.leftovers.filter(\.needsPassword)
        let names = Set(system.map(\.url.lastPathComponent))

        #expect(names == ["com.example.foo.helper.plist", "com.example.foo.helper", "Foo Tool", "com.example.foo.plist"])
        #expect(system.first { $0.url.lastPathComponent == "Foo Tool" }?.checkFirst == true, "a name match could be another app's")
        #expect(system.first { $0.url.lastPathComponent == "com.example.foo.helper" }?.checkFirst == false)
        withExtendedLifetime(root) {}
    }

    @Test func uninstallMovesSystemLeftoversToTheTrashWithOnePasswordPrompt() throws {
        let (root, inventory, shell) = try world()
        let app = try #require(inventory.scan(state: FixedSystemState()).first)

        let outcome = inventory.uninstall(app, leftovers: app.leftovers.map(\.url), state: FixedSystemState())

        #expect(outcome.failed.isEmpty, "\(outcome.failed)")
        #expect(shell.runs == 1, "one helper call, so at most one password prompt")
        #expect(
            shell.commands.contains { $0.last?.hasSuffix("LaunchDaemons/com.example.foo.helper.plist") == true },
            "the daemon goes through the helper, which stops it first")
        #expect(!FileManager.default.fileExists(atPath: root.path("sys/Library/PrivilegedHelperTools/com.example.foo.helper").path))
        #expect(FileManager.default.fileExists(atPath: root.path("home/.Trash/com.example.foo.helper").path))
        #expect(
            FileManager.default.fileExists(atPath: root.path("sys/Library/LaunchDaemons/com.example.foobar.plist").path), "another app's")
    }

    @Test func noSystemRootMeansNoSystemLeftovers() throws {
        let (root, _, _) = try world()
        let inventory = AppInventory(applicationFolders: [root.path("sys/Applications")], home: root.path("home"), fullDiskAccess: true)
        let app = try #require(inventory.scan(state: FixedSystemState()).first)
        #expect(app.leftovers.allSatisfy { !$0.needsPassword })
    }
}
