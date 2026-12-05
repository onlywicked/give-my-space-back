import DiskUsage
import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskMapFeature

@MainActor @Suite struct DiskMapSavedTests {
    @Test func opensOnTheStartScreenThatSaysWhenTheLastMeasurementWasAndCanShowIt() async throws {
        let world = try AppWorld()
        let store = try TempDir()
        let scans = SavedScans(file: store.url.appendingPathComponent("scans.json"))
        let first = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans)
        #expect(first.measuredAt == nil)
        await first.load()
        #expect(first.measuredAt != nil)

        let next = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans)
        #expect(!next.hasMeasured, "each launch starts on the start screen, with Scan Now")
        #expect(next.measuredAt != nil, "which says when the last measurement was")
        next.showLastMeasurement()
        #expect(next.hasMeasured)
        #expect(next.items.map(\.name) == first.items.map(\.name))
        #expect(next.savedAt != nil)
        #expect(!next.isLoading)
    }

    @Test func measuringAgainSaysWhatGrewSinceTheLastTime() async throws {
        let world = try AppWorld()
        let store = try TempDir()
        let scans = SavedScans(file: store.url.appendingPathComponent("scans.json"))
        await DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans).load()
        let added = Data(count: 3_000_000)
        try added.write(to: world.root.appendingPathComponent("code/idle/big.bin"))

        let model = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans)
        await model.refresh()

        #expect(model.savedAt == nil, "a fresh measurement is not the saved one")
        let growth = try #require(model.growth)
        let code = try #require(model.items.first { $0.name == "code" })
        #expect(growth.change(of: code) >= 3_000_000)
        #expect(growth.total >= 3_000_000)
    }

    @Test func goingIntoAFolderUsesItsLastMeasurementToo() async throws {
        let world = try AppWorld()
        let store = try TempDir()
        let scans = SavedScans(file: store.url.appendingPathComponent("scans.json"))
        let first = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans)
        await first.load()
        await first.open(try #require(first.items.first { $0.name == "code" }))

        let next = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans)
        next.showLastMeasurement()
        await next.open(try #require(next.items.first { $0.name == "code" }))
        #expect(next.savedAt != nil)
        #expect(Set(next.items.map(\.name)) == ["idle", "busy"])
    }

    @Test func removingAnItemForgetsTheSavedSizesAboveIt() async throws {
        let world = try AppWorld()
        let store = try TempDir()
        let scans = SavedScans(file: store.url.appendingPathComponent("scans.json"))
        let model = DiskMapModel(
            root: world.root, home: world.root, fullDiskAccess: true, trash: .folder(store.url.appendingPathComponent("trash")),
            savedScans: scans)
        await model.load()
        let bun = try #require(model.items.first { $0.name == ".bun" })
        #expect(await model.remove(bun, mode: .trash) == nil)

        let next = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: true, savedScans: scans)
        next.showLastMeasurement()
        #expect(!next.items.contains { $0.name == ".bun" })
    }
}

@Suite struct SavedScanFreshnessTests {
    @Test func aSavedFolderIsFreshUntilWhatIsInItChangesOrItIsTwoWeeksOld() throws {
        let dir = try TempDir()
        try dir.write("folder/a.bin", "a")
        let store = try TempDir()
        let scans = SavedScans(file: store.url.appendingPathComponent("scans.json"))
        let folder = dir.path("folder")
        let now = Date()
        scans.save([], of: folder, at: now)
        let saved = try #require(scans.scan(of: folder))
        #expect(scans.freshness(of: saved, folder: folder, now: now.addingTimeInterval(60)) == .fresh)
        #expect(scans.freshness(of: saved, folder: folder, now: now.addingTimeInterval(14 * 86_400)) == .tooOld)
        #expect(scans.freshness(of: saved, folder: folder, now: now.addingTimeInterval(-60)) == .tooOld, "saved in the future")

        // macOS changes a folder's date when something is added to it, renamed in it or removed from it.
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(30)], ofItemAtPath: folder.path)
        #expect(scans.freshness(of: saved, folder: folder, now: now.addingTimeInterval(60)) == .changed)
    }
}

@MainActor @Suite struct DiskMapFreshnessTests {
    @Test func anUnchangedFolderOpensFromItsSavedSizesAndAChangedOneIsMeasuredAgain() async throws {
        let home = try TempDir()
        try home.write("code/app/a.bin", String(repeating: "a", count: 20_000))
        let store = try TempDir()
        let scans = SavedScans(file: store.url.appendingPathComponent("scans.json"))
        let first = DiskMapModel(root: home.url, home: home.url, fullDiskAccess: true, savedScans: scans)
        await first.load()
        await first.open(try #require(first.items.first { $0.name == "code" }))

        // Deeper than the folder itself: its own date does not change, so its saved sizes are still used.
        try home.write("code/app/b.bin", String(repeating: "b", count: 200_000))
        let next = DiskMapModel(root: home.url, home: home.url, fullDiskAccess: true, savedScans: scans)
        next.showLastMeasurement()
        await next.open(try #require(next.items.first { $0.name == "code" }))
        #expect(next.savedAt != nil, "fresh: shown as saved")
        #expect(try #require(next.items.first { $0.name == "app" }).bytes < 200_000)

        // Something added right in it: its date changes, and it is measured again.
        try home.write("code/new.bin", String(repeating: "n", count: 30_000))
        let again = DiskMapModel(root: home.url, home: home.url, fullDiskAccess: true, savedScans: scans)
        again.showLastMeasurement()
        await again.open(try #require(again.items.first { $0.name == "code" }))
        #expect(again.savedAt == nil, "changed: measured again")
        #expect(again.items.contains { $0.name == "new.bin" })
        #expect(try #require(again.items.first { $0.name == "app" }).bytes >= 200_000)
    }
}
