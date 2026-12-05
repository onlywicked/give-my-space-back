import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskUsage

/// Walks stopped at random moments, on random trees: each ends, never reports more than is there or a negative size,
/// and a stream of sizes always finishes, so nothing is left running after Stop.
@Suite struct StopFuzzTests {
    private func randomTree(_ fuzz: inout Fuzz) throws -> TempDir {
        let dir = try TempDir()
        for index in 0..<fuzz.int(1..<400) {
            let depth = fuzz.int(0..<4)
            let folders = (0..<depth).map { _ in "d\(fuzz.int(0..<5))" }.joined(separator: "/")
            try dir.write("top\(index % 6)/\(folders)/f\(index).bin", String(repeating: "x", count: fuzz.int(0..<9_000)))
        }
        if fuzz.bool() { try FileManager.default.createSymbolicLink(at: dir.path("top0/loop"), withDestinationURL: dir.url) }
        return dir
    }

    /// Stops `stop` after a random short wait on another thread.
    private func stopSoon(_ stop: StopSignal, _ fuzz: inout Fuzz) {
        let wait = fuzz.int(0..<3_000)
        DispatchQueue.global().asyncAfter(deadline: .now() + .microseconds(wait)) { stop.stop() }
    }

    @Test func aWalkStoppedAtAnyMomentEndsWithNoMoreThanIsThere() throws {
        var fuzz = Fuzz(seed: 37)
        for _ in 0..<max(5, Fuzz.rounds / 20) {
            let dir = try randomTree(&fuzz)
            let whole = Sizer.measure(dir.url, skip: { _ in false }).bytes
            let stop = StopSignal()
            stopSoon(stop, &fuzz)
            let part = Sizer.measure(dir.url, until: .distantFuture, stop: stop, skip: { _ in false })
            #expect(part.bytes >= 0 && part.bytes <= whole, "\(part.bytes) of \(whole)")
            let files = LargestFiles.find(in: dir.url, access: DiskAccess(home: dir.url, fullDiskAccess: true), limit: 10, stop: stop)
            #expect(files.files.count <= 10)
            #expect(zip(files.files, files.files.dropFirst()).allSatisfy { $0.bytes >= $1.bytes }, "largest first")
            #expect(files.files.allSatisfy { $0.url.standardizedFileURL.path.hasPrefix(dir.url.standardizedFileURL.path) })
        }
    }

    @Test func aStreamOfSizesAlwaysFinishesWhenItsReaderLeavesOrStops() async throws {
        var fuzz = Fuzz(seed: 41)
        for _ in 0..<max(5, Fuzz.rounds / 20) {
            let dir = try randomTree(&fuzz)
            let entries = try FileManager.default.contentsOfDirectory(at: dir.url, includingPropertiesForKeys: nil)
            let stop = StopSignal()
            let leaveAfter = fuzz.int(0..<(entries.count + 1))
            if fuzz.bool() { stopSoon(stop, &fuzz) }
            let budget = fuzz.bool() ? TimeInterval.infinity : 0.001 * Double(fuzz.int(0..<5))
            let access = DiskAccess(home: dir.url, fullDiskAccess: true)
            let reader = Task {
                var seen = 0
                for await item in FolderSizes.sizes(of: entries, access: access, budget: budget, stop: stop) {
                    #expect(item.bytes >= 0)
                    seen += 1
                    if seen >= leaveAfter { break }
                }
                return seen
            }
            if fuzz.bool() { reader.cancel() }
            let seen = await reader.value
            #expect(seen <= entries.count)
        }
    }
}
