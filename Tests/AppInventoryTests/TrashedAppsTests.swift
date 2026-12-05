import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct TrashedAppsTests {
    private func app(_ relative: String, id: String, in root: TempDir) throws {
        try root.mkdir("\(relative)/Contents/MacOS")
        let name = URL(fileURLWithPath: relative).deletingPathExtension().lastPathComponent
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": name]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("\(relative)/Contents/Info.plist"))
        try root.write("\(relative)/Contents/MacOS/bin")
    }

    private func world() throws -> (root: TempDir, inventory: AppInventory) {
        let root = try TempDir()
        try app("home/.Trash/Figma.app", id: "com.figma.Desktop", in: root)
        try app("home/.Trash/Old Notes.app", id: "com.example.notes", in: root)
        try app("home/.Trash/Copy.app", id: "com.example.copy", in: root)
        try app("Applications/Copy.app", id: "com.example.copy", in: root)
        try root.write("home/Library/Caches/com.figma.Desktop/x")
        try root.write("home/Library/Application Support/Figma/data")
        try root.write("home/Library/Caches/com.example.copy/x")
        try root.write("home/Library/Caches/com.example.unrelated/x")
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")))
        return (root, inventory)
    }

    @Test func appsInTheTrashWithDataLeftAreListed() throws {
        let (root, inventory) = try world()
        let trashed = inventory.trashedApps(state: FixedSystemState())
        #expect(trashed.map(\.name) == ["Figma"], "no data left for Old Notes; Copy is still installed")
        #expect(Set(trashed[0].leftovers.map(\.url.lastPathComponent)) == ["com.figma.Desktop", "Figma"])
        withExtendedLifetime(root) {}
    }

    @Test func removingMovesOnlyTheChosenLeftoversOfAnAppStillInTheTrash() throws {
        let (root, inventory) = try world()
        let figma = try #require(inventory.trashedApps(state: FixedSystemState()).first)
        let cache = try #require(figma.leftovers.first { $0.url.lastPathComponent == "com.figma.Desktop" })
        let forged = root.path("home/Library/Caches/com.example.unrelated")

        let outcome = inventory.removeLeftovers(of: figma, leftovers: [cache.url, forged], state: FixedSystemState())

        #expect(outcome.removed == [cache.url.path])
        #expect(outcome.failed.map(\.path) == [forged.path], "only what was matched for this app")
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/Application Support/Figma").path), "not chosen")
        #expect(FileManager.default.fileExists(atPath: root.path("home/.Trash/Figma.app").path), "the app itself stays where it is")
    }

    @Test func nothingIsRemovedOnceTheAppIsBackOrRunning() throws {
        let (root, inventory) = try world()
        let figma = try #require(inventory.trashedApps(state: FixedSystemState()).first)
        let running = inventory.removeLeftovers(
            of: figma, leftovers: figma.leftovers.map(\.url), state: FixedSystemState(bundleIDs: ["com.figma.Desktop"]))
        #expect(running.removed.isEmpty)
        try FileManager.default.moveItem(at: root.path("home/.Trash/Figma.app"), to: root.path("Applications/Figma.app"))
        let back = inventory.removeLeftovers(of: figma, leftovers: figma.leftovers.map(\.url), state: FixedSystemState())
        #expect(back.removed.isEmpty)
        #expect(back.failed.first?.reason == "Figma is not in the Trash any more")
    }
}
