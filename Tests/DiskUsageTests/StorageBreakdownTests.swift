import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskUsage

@Suite struct StorageBreakdownTests {
    private func home() throws -> TempDir {
        let home = try TempDir()
        try home.write("Applications/Tool.app/Contents/MacOS/tool", String(repeating: "a", count: 40_000))
        try home.write("code/site/node_modules/x.js", String(repeating: "p", count: 80_000))
        try home.write("Library/Caches/com.x/c.bin", String(repeating: "l", count: 60_000))
        try home.write("Library/Containers/com.other/Data/d.bin", String(repeating: "g", count: 500_000))
        try home.write(".claude/projects/chat.jsonl", String(repeating: "c", count: 30_000))
        try home.write(".lmstudio/models/m.gguf", String(repeating: "m", count: 50_000))
        try home.write("Documents/report.pdf", String(repeating: "d", count: 70_000))
        return home
    }

    @Test func measuresEachCategoryOnceAndTheRestIsOther() throws {
        let home = try home()
        let breakdown = StorageBreakdown.measure(
            .init(home: home.url, applicationFolders: [home.path("Applications")], projectRoots: [home.path("code")]),
            access: DiskAccess(home: home.url, fullDiskAccess: true), used: 10_000_000, free: 5_000_000)

        func bytes(_ kind: StorageBreakdown.Kind) -> Int64 { breakdown.parts.first { $0.kind == kind }?.bytes ?? -1 }
        #expect(bytes(.apps) >= 40_000 && bytes(.apps) < 60_000)
        #expect(bytes(.projects) >= 80_000 && bytes(.projects) < 100_000)
        #expect(bytes(.aiTools) >= 80_000 && bytes(.aiTools) < 100_000)
        #expect(bytes(.library) >= 560_000, "with Disk Access the container is counted")
        #expect(bytes(.documents) >= 70_000)
        let known = breakdown.parts.filter { $0.kind != .other }.reduce(0) { $0 + $1.bytes }
        #expect(bytes(.other) == 10_000_000 - known)
        #expect(breakdown.free == 5_000_000)
    }

    @Test func withoutDiskAccessGuardedPlacesFallIntoOther() throws {
        let home = try home()
        let breakdown = StorageBreakdown.measure(
            .init(home: home.url, applicationFolders: [home.path("Applications")], projectRoots: [home.path("code")]),
            access: DiskAccess(home: home.url, fullDiskAccess: false), used: 10_000_000, free: 5_000_000)

        #expect(!breakdown.parts.contains { $0.kind == .documents }, "not measured, so not shown as its own part")
        #expect((breakdown.parts.first { $0.kind == .library }?.bytes ?? 0) < 100_000)
        #expect(!breakdown.complete)
    }

    @Test func projectRootsInsideAnotherCategoryAreCountedOnce() throws {
        let home = try TempDir()
        try home.write("Documents/code/app/big.bin", String(repeating: "b", count: 200_000))
        let breakdown = StorageBreakdown.measure(
            .init(home: home.url, applicationFolders: [], projectRoots: [home.path("Documents/code")]),
            access: DiskAccess(home: home.url, fullDiskAccess: true), used: 1_000_000, free: 0)

        let projects = breakdown.parts.first { $0.kind == .projects }?.bytes ?? 0
        let documents = breakdown.parts.first { $0.kind == .documents }?.bytes ?? 0
        #expect(projects >= 200_000)
        #expect(documents < 100_000, "the project folder is not counted again in Documents")
    }

    @Test func roundTripsThroughTheCache() throws {
        let home = try TempDir()
        let breakdown = StorageBreakdown(
            total: 100, free: 40, parts: [.init(kind: .apps, bytes: 10), .init(kind: .other, bytes: 50)],
            complete: true, measuredAt: Date(timeIntervalSince1970: 1_000))
        let url = home.path("cache/storage.json")

        try breakdown.save(to: url)

        #expect(StorageBreakdown.load(from: url) == breakdown)
    }
}
