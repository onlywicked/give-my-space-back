import DiskUsage
import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskMapFeature

/// A broken saved-scans file, odd folder names and any order of removals never crash Disk Map or corrupt its sizes.
@Suite struct DiskMapFuzzTests {
    @Test func aBrokenSavedScansFileIsIgnored() throws {
        let store = try TempDir()
        let file = store.url.appendingPathComponent("scans.json")
        let scans = SavedScans(file: file)
        scans.save([DiskItem(url: URL(fileURLWithPath: "/x/a"), name: "a", bytes: 10, isFolder: true)], of: URL(fileURLWithPath: "/x"))
        let good = try String(contentsOf: file, encoding: .utf8)
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds {
            try Data(fuzz.mutate(good).utf8).write(to: file)
            if let saved = scans.scan(of: URL(fileURLWithPath: "/x")) {
                _ = scans.freshness(of: saved, folder: URL(fileURLWithPath: "/x"))
            }
        }
    }

    @Test func anyFolderNameGivesABundleIDOrNone() {
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds * 10 {
            if let id = DiskItemIcons.bundleID(inName: fuzz.string(maxPieces: 6)) {
                #expect(id.split(separator: ".", omittingEmptySubsequences: false).count >= 2 && !id.contains(" "))
            }
        }
    }

    @Test func removalsInAnyOrderNeverMakeASizeNegative() {
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds {
            let index = DirectoryIndex()
            var paths = ["/r"]
            for _ in 0..<fuzz.int(1..<30) { paths.append(fuzz.pick(paths) + "/d\(fuzz.int(0..<5))") }
            index.record(
                Dictionary(
                    paths.map {
                        (
                            $0,
                            DirectoryIndex.Entry(bytes: Int64(fuzz.int(10_000_000..<900_000_000)), complete: true, profile: SpaceProfile())
                        )
                    }
                ) { a, _ in a })
            for _ in 0..<fuzz.int(1..<10) { index.remove(fuzz.pick(paths)) }
            for path in paths { #expect((index.entry(for: path)?.bytes ?? 0) >= 0) }
        }
    }
}
