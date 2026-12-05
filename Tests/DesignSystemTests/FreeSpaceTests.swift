import Foundation
import Observation
import Testing

@testable import DesignSystem

@MainActor struct FreeSpaceTests {
    @Test func changesOnlyWhenTheShownSizeChanges() {
        let reading = Box(DiskSpace(free: 455_000_000_000, total: 926_000_000_000))
        let space = FreeSpace { reading.value }
        #expect(space.text == "455 GB")

        let changes = Box(0)
        withObservationTracking {
            _ = space.disk
        } onChange: {
            changes.value += 1
        }
        reading.value = DiskSpace(free: 455_100_000_000, total: 926_000_000_000)
        space.refresh()
        #expect(changes.value == 0)

        reading.value = DiskSpace(free: 461_000_000_000, total: 926_000_000_000)
        space.refresh()
        #expect(changes.value == 1)
        #expect(space.text == "461 GB")
    }
}

private final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@Suite struct DiskSpaceReadingTests {
    @Test func theSpaceIsReadAgainOnlyWhenTheLastReadingIsOld() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var reads = 0
        let read = { () -> DiskSpace in
            reads += 1
            return DiskSpace(free: Int64(reads), total: 100)
        }
        #expect(DiskSpace.current(maxAge: 0, now: start, read: read).free == 1)
        #expect(DiskSpace.current(maxAge: 30, now: start.addingTimeInterval(10), read: read).free == 1, "a redraw reuses it")
        #expect(DiskSpace.current(maxAge: 30, now: start.addingTimeInterval(40), read: read).free == 2)
        #expect(DiskSpace.current(maxAge: 0, now: start.addingTimeInterval(41), read: read).free == 3, "after freeing space")
    }
}
