import DiskUsage
import Foundation
import TestSupport
import Testing

@testable import DiskMapFeature

/// Work Disk Map started for one folder never outlives it: leaving the folder ends its search for the largest files,
/// and what a slow check finds about one folder never lands on another.
@MainActor @Suite struct DiskMapGhostTests {
    @Test func leavingAFolderWhileItsLargestFilesAreFoundNeverLeavesStopShowing() async throws {
        let dir = try TempDir()
        for index in 0..<3_000 { try dir.write("big/\(index / 100)/\(index).bin", "x") }
        try dir.write("other/a.bin", String(repeating: "a", count: 9_000))
        let model = DiskMapModel(root: dir.url, home: dir.url, fullDiskAccess: true, owners: { _ in [:] })
        await model.load()
        let big = try #require(model.items.first { $0.name == "big" })

        await model.open(big)
        let finding = Task { await model.findLargestFiles() }
        for _ in 0..<2000 where !model.isFindingFiles { try await Task.sleep(for: .milliseconds(1)) }
        await model.goTo(index: 0)
        await finding.value

        #expect(!model.isFindingFiles, "the search for the folder left behind ended with it")
        #expect(!model.isWorking, "nothing is left for Stop to end")
        await model.findLargestFiles()
        #expect(!model.largestFiles.isEmpty, "the folder shown now gets its own search")
    }

    @Test func aSlowCheckOfOneFolderNeverOverwritesTheNextFolders() async throws {
        let dir = try TempDir()
        let old = Date().addingTimeInterval(-3 * 365 * 86_400)
        for name in ["a/old1", "a/old2", "b/old3", "b/old4"] {
            try dir.write("\(name)/f.bin", String(repeating: "o", count: 20_000))
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: dir.path("\(name)/f.bin").path)
        }
        // Spotlight answers about folder a only once the test lets it, after the person has moved on to folder b.
        let release = DispatchSemaphore(value: 0)
        let model = DiskMapModel(
            root: dir.path("a"), home: dir.url, fullDiskAccess: true,
            usedInLastYear: { url in
                if url.path.contains("/a/") { release.wait() }
                return true
            },
            owners: { _ in [:] })
        let first = Task { await model.load() }
        for _ in 0..<2000 where model.items.count < 2 || model.isLoading { try await Task.sleep(for: .milliseconds(1)) }
        model.path = [dir.path("b")]
        await model.load()
        #expect(model.unchangedForAYear.isEmpty, "Spotlight said both of b's folders were used")
        release.signal()
        release.signal()
        await first.value
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.unchangedForAYear.isEmpty, "folder a's answer, arriving late, changed nothing about folder b")
    }
}
