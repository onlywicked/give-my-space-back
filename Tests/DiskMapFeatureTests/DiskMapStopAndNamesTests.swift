import DiskUsage
import FolderNotes
import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskMapFeature

@MainActor @Suite struct DiskMapStopTests {
    @Test func stopEndsEveryKindOfSizingAndSaysWhatWasLeft() async throws {
        let dir = try TempDir()
        // Enough files that sizing them without a time limit is still running when Stop is pressed.
        for index in 0..<20_000 { try dir.write("big/\(index / 1000)/\(index).bin", "x") }
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true, sizingBudget: 0)

        let loading = Task { await model.load() }
        for _ in 0..<2000 where model.stillSizing.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        #expect(model.isWorking, "still sizing after the list is shown")
        model.stop()
        await loading.value

        #expect(!model.isWorking)
        #expect(model.sizingStopped)
        #expect(!model.showsDiskTotals, "the hidden share is only known once every size is in")
        #expect(model.items.first { $0.name == "big" }?.stillSizing == true, "its size stays an at-least")
        await model.load()
        #expect(!model.sizingStopped, "measuring again starts fresh")
    }

    @Test func aMeasurementThatReplacesAnotherIsNotStoppedWithIt() async throws {
        let dir = try TempDir()
        // Several folders, so the first measurement still has items coming in while the second runs.
        for folder in 0..<6 {
            for index in 0..<2000 { try dir.write("big\(folder)/\(index / 100)/\(index).bin", "x") }
        }
        try dir.write("small/a.bin", String(repeating: "a", count: 20_000))
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true)

        let first = Task { await model.load() }
        for _ in 0..<2000 where !model.isLoading { try await Task.sleep(for: .milliseconds(1)) }
        let second = Task { await model.refresh() }
        await first.value
        await second.value

        #expect(model.items.count == 7)
        #expect(model.items.allSatisfy { !$0.stillSizing && $0.bytes > 0 }, "\(model.items.map { "\($0.name) \($0.bytes)" })")
        #expect(!model.sizingStopped)
    }

    @Test func stopAlsoEndsTheSearchForLargestFiles() async throws {
        let dir = try TempDir()
        for index in 0..<3000 { try dir.write("big/\(index / 100)/\(index).bin", "x") }
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true)
        let finding = Task { await model.findLargestFiles() }
        for _ in 0..<200 where !model.isFindingFiles { try await Task.sleep(for: .milliseconds(1)) }
        model.stop()
        await finding.value
        let first = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true)
        let loading = Task { await first.load() }
        for _ in 0..<2000 where !first.isLoading { try await Task.sleep(for: .milliseconds(1)) }
        first.stop()
        await loading.value
        #expect(first.sizingStopped, "stopped before every folder was sized")
        #expect(!model.isFindingFiles && !model.isWorking)
    }
}

@MainActor @Suite struct DiskMapCatalogTitleTests {
    private func catalog(home: URL) throws -> FolderCatalog {
        try FolderCatalog(
            files: FolderCatalog.Files(
                apps: """
                    apps:
                      "Grammarly Desktop": ["~/Library/Containers/com.grammarly.ProjectLlama"]
                    only-copy: []
                    extensions: {}
                    """,
                macos: "features: {}\ncomponents: []", folders: "folders: {}", bundles: "bundles: {}"),
            home: home)
    }

    @Test func aKnownFolderIsNamedFromTheCatalogAndAGoneAppByName() async throws {
        let home = try TempDir()
        try home.write("Library/Containers/com.grammarly.ProjectLlama/a.bin", String(repeating: "g", count: 8_000))
        try home.write("Library/Containers/us.zoom.xos/b.bin", String(repeating: "z", count: 4_000))
        let installed = DiskMapModel(
            root: home.path("Library/Containers"), home: home.url, fullDiskAccess: true,
            owners: { folders in
                Dictionary(
                    uniqueKeysWithValues: folders.map { ($0.name, FolderOwner.app($0.name == "us.zoom.xos" ? "zoom.us" : "Grammarly")) })
            }, catalog: try catalog(home: home.url))
        await installed.load()
        let grammarly = try #require(installed.items.first { $0.name == "com.grammarly.ProjectLlama" })
        let zoom = try #require(installed.items.first { $0.name == "us.zoom.xos" })
        #expect(installed.title(for: grammarly) == "Grammarly Desktop sandbox, with its data")
        #expect(installed.title(for: zoom) == "zoom.us sandbox, with its data", "no catalog entry: the place's note")

        let gone = DiskMapModel(
            root: home.path("Library/Containers"), home: home.url, fullDiskAccess: true,
            owners: { folders in Dictionary(uniqueKeysWithValues: folders.map { ($0.name, FolderOwner.notInstalled(nil)) }) },
            catalog: try catalog(home: home.url))
        await gone.load()
        let left = try #require(gone.items.first { $0.name == "com.grammarly.ProjectLlama" })
        #expect(gone.title(for: left) == "Left by Grammarly Desktop, which is not installed")
    }
}

@MainActor @Suite struct DiskMapSystemSpaceTests {
    @Test func snapshotsOtherAppsMadeAreNamedAtTheTopOfTheDisk() async throws {
        let volume = try TempDir()
        try volume.write("Users/me/a.bin", String(repeating: "a", count: 8_000))
        let model = DiskMapModel(root: volume.url, home: volume.path("Users/me"), fullDiskAccess: true, volume: volume.url)
        model.snapshotList = {
            """
            Snapshots for disk /:
            com.apple.TimeMachine.2026-11-30-101500.local
            com.bombich.ccc.7B2D41A4-6F0C-4B8E-9C3A-2A7F1E0B5D11.2026-11-29-020000
            com.apple.os.update-1234ABCD
            """
        }

        await model.load()

        #expect(model.otherSnapshots == ["Carbon Copy Cloner"], "named from the folder catalog")
    }

    @Test func anotherAccountsFolderIsMeasuredWithAnAdministratorPassword() async throws {
        let volume = try TempDir()
        try volume.write("Users/me/a.bin", String(repeating: "a", count: 8_000))
        try volume.write("Users/kid/Documents/b.bin", String(repeating: "b", count: 64_000))
        let model = DiskMapModel(root: volume.url, home: volume.path("Users/me"), fullDiskAccess: true, volume: volume.url)
        model.adminShell = HelperShell(root: volume.url, home: volume.path("Users/me"))
        model.snapshotList = { nil }
        await model.load()
        let kid = try #require(model.items.first { $0.label == "Users/kid" })
        #expect(model.isOtherAccount(kid))
        #expect(!model.isOtherAccount(try #require(model.items.first { $0.label == "Users/me" })))

        #expect(await model.measureAsAdmin(kid) == nil)

        let measured = try #require(model.items.first { $0.label == "Users/kid" })
        #expect(measured.bytes >= 64_000 && measured.complete)
    }

    @Test func makersComeFromTheSnapshotNamesAndAppleOnesAreLeftOut() {
        let list =
            "com.apple.TimeMachine.2026-11-30-101500.local\ncom.bombich.ccc.7B2D41A4-6F0C-4B8E-9C3A-2A7F1E0B5D11\ncom.bombich.ccc.2026-11-29\ncom.shirtpocket.sd.123\n"
        #expect(OtherSnapshots.makers(inList: list) == ["com.bombich.ccc", "com.shirtpocket.sd"])
    }
}

@Suite struct DiskItemIconTests {
    @Test func aFolderNamedForAnAppGivesItsBundleID() {
        #expect(DiskItemIcons.bundleID(inName: "us.zoom.xos") == "us.zoom.xos")
        #expect(DiskItemIcons.bundleID(inName: "group.com.example.App") == "com.example.App")
        #expect(DiskItemIcons.bundleID(inName: "2BUA8C4S2C.com.1password") == "com.1password")
        #expect(DiskItemIcons.bundleID(inName: "com.tinyspeck.slackmacgap.savedState") == "com.tinyspeck.slackmacgap")
        #expect(DiskItemIcons.bundleID(inName: "Microsoft Teams.app") == nil)
        #expect(DiskItemIcons.bundleID(inName: ".bun") == nil)
        #expect(DiskItemIcons.bundleID(inName: "node_modules") == nil)
    }
}
