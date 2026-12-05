import DiskUsage
import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskMapFeature

@MainActor @Suite struct DirectoryIndexTests {
    @Test func openingAFolderMeasuredWithItsParentTakesItsSizesFromTheIndex() async throws {
        let home = try TempDir()
        try home.write("code/app/big/a.bin", String(repeating: "a", count: 12_000_000))
        try home.write("code/app/small/b.bin", String(repeating: "b", count: 4_000))
        let model = DiskMapModel(root: home.url, home: home.url, fullDiskAccess: true)
        await model.load()
        let code = try #require(model.items.first { $0.name == "code" })

        // Added after the measurement: a folder opened from the index still shows what was measured.
        try home.write("code/app/big/later.bin", String(repeating: "c", count: 12_000_000))
        await model.open(code)
        let app = try #require(model.items.first { $0.name == "app" })
        #expect(app.bytes < 20_000_000, "from the index, not walked again")
        #expect(app.complete && app.profile != nil)

        await model.refresh()
        #expect(try #require(model.items.first { $0.name == "app" }).bytes > 20_000_000, "Scan Again measures it anew")
    }

    @Test func smallFoldersAreNotKeptAndAreSizedWhenOpened() {
        let index = DirectoryIndex()
        index.record([
            "/x/big": .init(bytes: 50_000_000, complete: true, profile: SpaceProfile()),
            "/x/tiny": .init(bytes: 1_000, complete: true, profile: SpaceProfile()),
        ])
        #expect(index.entry(for: "/x/big") != nil)
        #expect(index.entry(for: "/x/tiny") == nil, "under the size the index keeps")
    }

    @Test func removingAFolderTakesItAndWhatIsInsideOutAndShrinksTheFoldersAboveIt() {
        let index = DirectoryIndex()
        index.record([
            "/x": .init(bytes: 300_000_000, complete: true, profile: SpaceProfile()),
            "/x/a": .init(bytes: 200_000_000, complete: true, profile: SpaceProfile()),
            "/x/a/b": .init(bytes: 100_000_000, complete: true, profile: SpaceProfile()),
        ])
        index.remove("/x/a")
        #expect(index.entry(for: "/x/a") == nil && index.entry(for: "/x/a/b") == nil)
        #expect(index.entry(for: "/x")?.bytes == 100_000_000)
    }

    @Test func aFolderLeftOutOfTheWalkMakesOnlyTheFoldersAboveItIncomplete() throws {
        let dir = try TempDir()
        try dir.write("tree/open/a.bin", String(repeating: "a", count: 12_000_000))
        try dir.write("tree/locked/b.bin", String(repeating: "b", count: 12_000_000))
        var found: [String: DirectoryIndex.Entry] = [:]
        let tree = dir.path("tree").path
        _ = Sizer.profile(
            dir.path("tree"), skip: { $0.lastPathComponent == "locked" },
            folders: { found[$0.path] = .init(bytes: $0.bytes, complete: $0.complete, profile: $0.profile) })
        #expect(found[tree + "/open"]?.complete == true)
        #expect(found[tree]?.complete == false)
        #expect((found[tree + "/open"]?.profile.bytes(of: .thisMonth) ?? 0) > 0)
    }
}

@Suite struct FolderStackTests {
    @Test func foldersUnderTheSmallestSizeAreAddedUpButNotKept() throws {
        let dir = try TempDir()
        try dir.write("tree/big/a.bin", String(repeating: "a", count: 12_000_000))
        for index in 0..<50 { try dir.write("tree/small\(index)/b.bin", "b") }
        var kept: [String] = []
        let (measured, _) = Sizer.profile(
            dir.path("tree"), skip: { _ in false }, folders: { kept.append($0.path) }, smallestFolder: 10_000_000)
        #expect(Set(kept.map { URL(fileURLWithPath: $0).lastPathComponent }) == ["tree", "big"])
        #expect(measured.bytes > 12_000_000)
    }
}
