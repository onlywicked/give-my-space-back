import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite(.serialized) struct PluginsTests {
    private func app(_ relative: String, id: String, in root: TempDir) throws {
        try root.mkdir("\(relative)/Contents/MacOS")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": "x"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("\(relative)/Contents/Info.plist"))
        try root.write("\(relative)/Contents/MacOS/bin")
    }

    /// Two makers: Sound Co with one app, Big Co with two. Signing teams are read from the bundle's name here.
    private func world() throws -> (root: TempDir, inventory: AppInventory) {
        let root = try TempDir()
        try app("sys/Applications/Mixer.app", id: "com.soundco.mixer", in: root)
        try app("sys/Applications/Big Writer.app", id: "com.bigco.writer", in: root)
        try app("sys/Applications/Big Sheets.app", id: "com.bigco.sheets", in: root)
        try root.write("sys/Library/Audio/Plug-Ins/HAL/SoundCo Loopback.driver/Contents/Info.plist")
        try root.write("home/Library/Audio/Plug-Ins/Components/SoundCo EQ.component/Contents/Info.plist")
        try root.write("sys/Library/Audio/Plug-Ins/HAL/BigCo Audio.driver/Contents/Info.plist")
        try root.write("sys/Library/PreferencePanes/Other.prefPane/Contents/Info.plist")
        let teams: [String: String] = [
            "Mixer.app": "SOUND1", "SoundCo Loopback.driver": "SOUND1", "SoundCo EQ.component": "SOUND1",
            "Big Writer.app": "BIG001", "Big Sheets.app": "BIG001", "BigCo Audio.driver": "BIG001", "Other.prefPane": "OTHER1",
        ]
        let inventory = AppInventory(
            applicationFolders: [root.path("sys/Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")), systemRoot: root.path("sys"),
            adminShell: HelperShell(root: root.path("sys"), home: root.path("home")), teamID: { teams[$0.lastPathComponent] })
        return (root, inventory)
    }

    @Test func plugInsSignedByTheAppsMakerAreLeftoversToCheck() throws {
        let (root, inventory) = try world()
        let apps = inventory.scan(state: FixedSystemState())
        let mixer = try #require(apps.first { $0.bundleID == "com.soundco.mixer" })
        let plugIns = mixer.leftovers.filter { $0.match == .sameMaker }

        #expect(Set(plugIns.map(\.url.lastPathComponent)) == ["SoundCo Loopback.driver", "SoundCo EQ.component"])
        #expect(plugIns.allSatisfy { $0.checkFirst }, "a signature says who made it, not which app installed it")
        #expect(plugIns.first { $0.url.lastPathComponent == "SoundCo Loopback.driver" }?.needsPassword == true)
        #expect(plugIns.first { $0.url.lastPathComponent == "SoundCo EQ.component" }?.needsPassword == false)
        withExtendedLifetime(root) {}
    }

    @Test func aMakerWithAnotherInstalledAppKeepsItsPlugIns() throws {
        let (root, inventory) = try world()
        let writer = try #require(inventory.scan(state: FixedSystemState()).first { $0.bundleID == "com.bigco.writer" })
        #expect(!writer.leftovers.contains { $0.match == .sameMaker }, "Big Sheets may be the app that uses it")
        withExtendedLifetime(root) {}
    }

    @Test func uninstallMovesASystemPlugInToTheTrash() throws {
        let (root, inventory) = try world()
        let mixer = try #require(inventory.scan(state: FixedSystemState()).first { $0.bundleID == "com.soundco.mixer" })

        let outcome = inventory.uninstall(mixer, leftovers: mixer.leftovers.map(\.url), state: FixedSystemState())

        #expect(outcome.failed.isEmpty, "\(outcome.failed)")
        #expect(FileManager.default.fileExists(atPath: root.path("home/.Trash/SoundCo Loopback.driver").path))
        #expect(FileManager.default.fileExists(atPath: root.path("sys/Library/PreferencePanes/Other.prefPane").path))
    }
}
