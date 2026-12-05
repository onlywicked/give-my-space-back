import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

@MainActor @Suite struct TrashedAppsModelTests {
    private func world() throws -> (root: TempDir, model: TrashedAppsModel) {
        let root = try TempDir()
        for (name, id) in [("Figma", "com.figma.Desktop"), ("Zoomer", "com.example.zoomer")] {
            try root.mkdir("home/.Trash/\(name).app/Contents")
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: root.path("home/.Trash/\(name).app/Contents/Info.plist"))
            try root.write("home/Library/Caches/\(id)/x")
            try root.write("home/Library/Application Support/\(name)/data")
        }
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")))
        let defaults = try #require(UserDefaults(suiteName: "gmsb-test-\(UUID().uuidString)"))
        return (
            root,
            TrashedAppsModel(
                inventory: inventory, defaults: defaults, state: { FixedSystemState() },
                forgetHomebrewRecord: { forgotten.append($0.path) })
        )
    }

    private let forgotten = LockedArray<String>([])

    @Test func cleaningAnAppsLeftoversAlsoClearsHomebrewsRecordOfIt() async throws {
        let (root, model) = try world()
        _ = await model.refresh()
        await model.removeChosen()
        #expect(Set(forgotten.values) == ["/Applications/Figma.app", "/Applications/Zoomer.app"], "where Homebrew put them")
        withExtendedLifetime(root) {}
    }

    @Test func listsNewAppsOnceAndStartsWithOnlyTheSafeLeftoversTicked() async throws {
        let (root, model) = try world()
        let first = await model.refresh()
        #expect(Set(first.map(\.name)) == ["Figma", "Zoomer"])
        #expect(await model.refresh().isEmpty, "each app is new only once")
        #expect(model.chosenCount == 2, "the caches; app data by name is to check first")
        withExtendedLifetime(root) {}
    }

    @Test func aMutedAppIsNotListedAgain() async throws {
        let (root, model) = try world()
        _ = await model.refresh()
        let zoomer = try #require(model.apps.first { $0.name == "Zoomer" })
        model.mute(zoomer)
        #expect(model.apps.map(\.name) == ["Figma"])
        _ = await model.refresh()
        #expect(model.apps.map(\.name) == ["Figma"])
        withExtendedLifetime(root) {}
    }

    @Test func removingMovesTheTickedLeftoversAndListsAgain() async throws {
        let (root, model) = try world()
        _ = await model.refresh()
        await model.removeChosen()
        #expect(model.lastFailures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.path("home/Library/Caches/com.figma.Desktop").path))
        #expect(FileManager.default.fileExists(atPath: root.path("home/Library/Application Support/Figma").path), "not ticked")
        #expect(model.chosenCount == 0)
    }
}
