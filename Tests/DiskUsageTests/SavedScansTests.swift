import Foundation
import TestSupport
import Testing

@testable import DiskUsage

struct SavedScansTests {
    private let gb: Int64 = 1_000_000_000

    private func item(_ name: String, _ bytes: Int64) -> DiskItem {
        DiskItem(url: URL(fileURLWithPath: "/Users/me/\(name)"), name: name, bytes: bytes, isFolder: true)
    }

    @Test func readsBackWhatWasSaved() throws {
        let temp = try TempDir()
        let store = SavedScans(file: temp.url.appendingPathComponent("scans.json"))
        let folder = URL(fileURLWithPath: "/Users/me")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        store.save([item("code", 10 * gb), item("Movies", 2 * gb)], of: folder, at: date)

        let read = try #require(SavedScans(file: temp.url.appendingPathComponent("scans.json")).scan(of: folder))
        #expect(read.date == date)
        #expect(read.items.map(\.name) == ["code", "Movies"])
        #expect(read.items.map(\.bytes) == [10 * gb, 2 * gb])
        #expect(store.scan(of: URL(fileURLWithPath: "/Users/me/code")) == nil)
    }

    @Test func keepsTheFiftyMostRecentFolders() throws {
        let temp = try TempDir()
        let store = SavedScans(file: temp.url.appendingPathComponent("scans.json"))
        for index in 0..<55 {
            store.save([item("a", gb)], of: URL(fileURLWithPath: "/f\(index)"), at: Date(timeIntervalSince1970: Double(index)))
        }
        #expect(store.scan(of: URL(fileURLWithPath: "/f4")) == nil)
        #expect(store.scan(of: URL(fileURLWithPath: "/f5")) != nil)
        #expect(store.scan(of: URL(fileURLWithPath: "/f54")) != nil)
    }

    @Test func forgetsAFolderAndEveryFolderAboveIt() throws {
        let temp = try TempDir()
        let store = SavedScans(file: temp.url.appendingPathComponent("scans.json"))
        for path in ["/Users", "/Users/me", "/Users/me/code", "/Users/other"] {
            store.save([item("a", gb)], of: URL(fileURLWithPath: path), at: .now)
        }
        store.forget(above: URL(fileURLWithPath: "/Users/me/code/app"))
        #expect(store.scan(of: URL(fileURLWithPath: "/Users")) == nil)
        #expect(store.scan(of: URL(fileURLWithPath: "/Users/me")) == nil)
        #expect(store.scan(of: URL(fileURLWithPath: "/Users/me/code")) == nil)
        #expect(store.scan(of: URL(fileURLWithPath: "/Users/other")) != nil)
    }

    @Test func growthComparesEachItemWithTheLastMeasurement() {
        let before = SavedScan(date: Date(timeIntervalSince1970: 0), items: [item("code", 10 * gb), item("Movies", 2 * gb)])
        let growth = Growth(since: before, now: [item("code", 13 * gb), item("Movies", 2 * gb), item("new", gb)])

        #expect(growth.since == before.date)
        #expect(growth.total == 4 * gb)
        #expect(growth.change(of: item("code", 0)) == 3 * gb)
        #expect(growth.change(of: item("new", 0)) == gb, "an item that was not there grew by all of it")
        #expect(growth.change(of: item("Movies", 0)) == 0)
    }

    @Test func onlyChangesOverAHundredMegabytesAndOnePercentAreWorthShowing() {
        let mb: Int64 = 1_000_000
        #expect(Growth.isNotable(150 * mb, folderTotal: 10 * gb))
        #expect(Growth.isNotable(-150 * mb, folderTotal: 10 * gb))
        #expect(!Growth.isNotable(90 * mb, folderTotal: 1 * gb), "under 100 MB")
        #expect(!Growth.isNotable(2 * gb, folderTotal: 300 * gb), "under 1% of the folder")
    }
}

@Suite struct DiskItemDecodingTests {
    @Test func aMeasurementSavedBeforeProtectionWasKeptStillLoads() throws {
        let old = #"{"url":"file:///tmp/a","name":"a","bytes":5,"isFolder":true,"needsAccess":false,"label":"a","complete":true}"#
        let item = try JSONDecoder().decode(DiskItem.self, from: Data(old.utf8))
        #expect(item.bytes == 5)
        #expect(!item.protectedByMacOS)
        let again = try JSONDecoder().decode(
            DiskItem.self, from: JSONEncoder().encode(DiskItem(url: item.url, name: "a", bytes: 0, isFolder: true, protectedByMacOS: true)))
        #expect(again.protectedByMacOS)
    }
}
