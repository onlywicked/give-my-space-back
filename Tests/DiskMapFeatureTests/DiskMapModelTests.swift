import DiskUsage
import FolderNotes
import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskMapFeature

@MainActor @Suite struct DiskMapModelTests {
    @Test func listsChildrenLargestFirstAndNavigates() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(root: world.root, home: world.root)

        await model.load()

        let names = model.items.map(\.name)
        #expect(model.items.map(\.bytes) == model.items.map(\.bytes).sorted(by: >), "largest first: \(names)")
        #expect(names.contains("code") && names.contains(".bun"))
        #expect(model.totalBytes == model.items.reduce(0) { $0 + $1.bytes })

        let code = try #require(model.items.first { $0.name == "code" })
        await model.open(code)
        #expect(model.path.map(\.lastPathComponent) == [world.root.lastPathComponent, "code"])
        #expect(Set(model.items.map(\.name)) == ["idle", "busy"])

        await model.goTo(index: 0)
        #expect(model.path.count == 1)
    }

    @Test func stoppingKeepsWhatWasMeasuredAndMeasuresAgainNextTime() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(root: world.root, home: world.root)
        let loading = Task { await model.load() }
        model.stop()
        await loading.value

        #expect(!model.isLoading)
        #expect(model.pending.isEmpty)
        await model.load()
        #expect(model.items.contains { $0.name == "code" }, "a stopped folder is measured again, not taken from the cache")
    }

    @Test func sortsByName() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(root: world.root, home: world.root)
        await model.load()
        model.sort = .name
        let names = model.sortedItems.map(\.name)
        #expect(names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test func goingBackReusesMeasurementsUntilRefresh() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(root: world.root, home: world.root)
        await model.load()
        let before = try #require(model.items.first { $0.name == ".bun" }).bytes
        try FileManager.default.removeItem(at: world.root.appendingPathComponent(".bun"))

        let code = try #require(model.items.first { $0.name == "code" })
        await model.open(code)
        await model.goTo(index: 0)
        #expect(model.items.first { $0.name == ".bun" }?.bytes == before, "back navigation is instant")

        await model.refresh()
        #expect(!model.items.contains { $0.name == ".bun" })
    }

    @Test func guardedFoldersAreListedButNeverOpenedWithoutDiskAccess() async throws {
        let world = try AppWorld()
        try AppWorld.write(world.root, "Documents/report.pdf", String(repeating: "r", count: 50_000))
        try AppWorld.write(world.root, "Library/Caches/a.bin", String(repeating: "a", count: 20_000))
        try AppWorld.write(world.root, "Library/Containers/com.other/Data/b.bin", String(repeating: "b", count: 300_000))
        let model = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: false)

        await model.load()

        let documents = try #require(model.items.first { $0.name == "Documents" })
        #expect(documents.needsAccess && documents.bytes == 0, "listed so the person knows it is there")
        let library = try #require(model.items.first { $0.name == "Library" })
        #expect(library.bytes < 100_000, "the container inside is not read")
        await model.open(documents)
        #expect(model.path.count == 1, "a guarded folder does not open")
    }

    @Test func trashRefusesOutsideHomeAndRemovesInside() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(root: world.root, home: world.root.appendingPathComponent("code"))
        await model.load()
        let bun = try #require(model.items.first { $0.name == ".bun" })

        let refused = await model.remove(bun, mode: .delete)
        #expect(refused != nil, "outside the home folder")
        #expect(world.exists(".bun"))

        let inside = DiskMapModel(root: world.root.appendingPathComponent("code"), home: world.root.appendingPathComponent("code"))
        await inside.load()
        let idle = try #require(inside.items.first { $0.name == "idle" })
        let error = await inside.remove(idle, mode: .delete)
        #expect(error == nil)
        #expect(!world.exists("code/idle"))
        #expect(!inside.items.contains { $0.name == "idle" })
    }

    @Test func removingWhileAnotherCleanupRunsIsTurnedAway() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(
            root: world.root, home: world.root, fullDiskAccess: true, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        await model.load()
        let bun = try #require(model.items.first { $0.name == ".bun" })
        let lock = OperationLock(home: world.root).url
        try FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        holder.arguments = [
            "-e", "use Fcntl qw(:flock); open(my $f, '>', $ARGV[0]) or die; flock($f, LOCK_EX) or die; print $f 'Apps'; $f->flush; sleep 5",
            lock.path,
        ]
        try holder.run()
        defer { holder.terminate() }
        try await Task.sleep(for: .milliseconds(600))

        let message = await model.remove(bun, mode: .trash)

        #expect(message?.contains("another cleanup is running (Apps)") == true)
        #expect(FileManager.default.fileExists(atPath: bun.url.path))
    }
}

@MainActor @Suite struct WholeDiskMapTests {
    @Test func theTopOfTheDiskListsWhatAPersonCanActOn() async throws {
        let volume = try TempDir()
        try volume.write("Users/me/code/a.bin", String(repeating: "a", count: 20_000))
        try volume.write("Applications/App.app/x", String(repeating: "b", count: 10_000))
        try volume.write("System/Library/core", String(repeating: "c", count: 30_000))
        let model = DiskMapModel(root: volume.url, home: volume.path("Users/me"), fullDiskAccess: true, volume: volume.url)

        await model.load()

        #expect(model.items.map(\.label).contains("Users/me"))
        #expect(model.items.map(\.label).contains("Applications"))
        #expect(!model.items.contains { $0.name == "System" })
        #expect(!model.canSelectAny, "nothing at the top of the disk goes to the Trash, so Select is not offered")
        await model.open(try #require(model.items.first { $0.label == "Users/me" }))
        #expect(model.canSelectAny)
    }

    @Test func insightsAddUpTheFolderAndListWhatHasNotChangedInAYear() async throws {
        let dir = try TempDir()
        let old = Date().addingTimeInterval(-500 * 86_400)
        try dir.write("Movies/trip.mov", String(repeating: "x", count: 32 * 1024), modified: old)
        try dir.write("Archive.zip", String(repeating: "x", count: 16 * 1024), modified: old)
        try dir.write("code/app/main.swift", String(repeating: "x", count: 8 * 1024))
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true)

        await model.load()

        #expect(model.insights.bytes(of: .videos) > 0 && model.insights.bytes(of: .archives) > 0 && model.insights.bytes(of: .code) > 0)
        #expect(model.insights.bytes(of: .thisMonth) > 0 && model.insights.bytes(of: .upTo2Years) > 0)
        #expect(model.unchangedForAYear.map(\.name) == ["Movies", "Archive.zip"], "largest first, and never the folder changed today")
    }

    @Test func somethingOpenedOrAddedInTheLastYearIsNotUnused() async throws {
        let dir = try TempDir()
        let old = Date().addingTimeInterval(-500 * 86_400)
        try dir.write("Movies/trip.mov", String(repeating: "x", count: 32 * 1024), modified: old)
        try dir.write("Archive.zip", String(repeating: "x", count: 16 * 1024), modified: old)
        let model = DiskMapModel(
            root: dir.url, home: dir.url, fullDiskAccess: true, usedInLastYear: { $0.lastPathComponent == "Movies" })

        await model.load()

        #expect(model.unchangedForAYear.map(\.name) == ["Archive.zip"], "a movie watched this year is in use")
    }

    @Test func selectedItemsGoToTheTrashTogetherAndTopFoldersCannotBeChosen() async throws {
        let volume = try TempDir()
        try volume.write("Users/me/Downloads/a.dmg", String(repeating: "a", count: 20_000))
        try volume.write("Users/me/Movies/b.mov", String(repeating: "b", count: 10_000))
        try volume.write("Users/me/code/c.swift", String(repeating: "c", count: 5_000))
        let home = volume.path("Users/me")
        let model = DiskMapModel(
            root: volume.url, home: home, fullDiskAccess: true, trash: .folder(volume.path("Trash")), volume: volume.url)
        await model.load()
        let top = try #require(model.items.first { $0.label == "Users/me" })
        #expect(!model.canSelect(top), "the home folder itself")

        await model.open(top)
        let downloads = try #require(model.items.first { $0.name == "Downloads" })
        let movies = try #require(model.items.first { $0.name == "Movies" })
        model.selection = [downloads.id, movies.id]
        #expect(model.selectedBytes == downloads.bytes + movies.bytes)

        let problem = await model.removeSelected()

        #expect(problem == nil)
        #expect(model.items.map(\.name) == ["code"])
        #expect(model.selection.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Downloads").path))
    }

    @Test func largestFilesAreTheBiggestFilesAnywhereInTheFolder() async throws {
        let dir = try TempDir()
        try dir.write("Movies/trip.mov", String(repeating: "x", count: 64 * 1024))
        try dir.write("code/a/b/c/big.bin", String(repeating: "x", count: 128 * 1024))
        try dir.write("small.txt", "s")
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true)

        await model.findLargestFiles()

        #expect(model.largestFiles.prefix(2).map(\.name) == ["big.bin", "trip.mov"])
        #expect(model.largestFiles.allSatisfy { !$0.isFolder })
    }

    @Test func aFolderThatTakesTooLongShowsAtLeastThenItsFullSize() async throws {
        let dir = try TempDir()
        for index in 0..<3000 { try dir.write("big/\(index / 100)/\(index).bin", "x") }
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true, sizingBudget: 0)

        await model.load()

        let item = try #require(model.items.first { $0.name == "big" })
        #expect(item.complete, "refined in the background once the list was shown")
        #expect(model.stillSizing.isEmpty)
    }

    @Test func aCacheNamedForAnAppSaysWhichAppOrThatItIsGone() async throws {
        let home = try TempDir()
        try home.write("Library/Containers/us.zoom.xos/a.bin", String(repeating: "z", count: 8_000))
        try home.write("Library/Containers/com.example.gone/b.bin", String(repeating: "g", count: 4_000))
        let model = DiskMapModel(
            root: home.path("Library/Containers"), home: home.url, fullDiskAccess: true,
            owners: { folders in
                Dictionary(
                    uniqueKeysWithValues: folders.map {
                        ($0.name, $0.name == "us.zoom.xos" ? FolderOwner.app("zoom.us") : $0.onlyApps ? .notInstalled(nil) : .app("?"))
                    })
            })

        await model.load()

        let zoom = try #require(model.items.first { $0.name == "us.zoom.xos" })
        let gone = try #require(model.items.first { $0.name == "com.example.gone" })
        #expect(model.note(for: zoom)?.title(owner: model.owner(of: zoom)) == "zoom.us sandbox, with its data")
        #expect(model.note(for: gone)?.title(owner: model.owner(of: gone)) == "Left by an app that is not installed")
    }
}
