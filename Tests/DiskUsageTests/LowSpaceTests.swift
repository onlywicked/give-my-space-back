import Testing

@testable import DiskUsage

struct LowSpaceTests {
    private let gb: Int64 = 1_000_000_000

    @Test func lowIsUnderTenPercentOrThirtyGBWhicheverIsSmaller() {
        #expect(LowSpace.isLow(free: 28 * gb, total: 926 * gb))
        #expect(!LowSpace.isLow(free: 60 * gb, total: 926 * gb), "under 10% but above 30 GB is fine on a big disk")
        #expect(LowSpace.isLow(free: 20 * gb, total: 256 * gb), "a small disk warns under 10%")
        #expect(!LowSpace.isLow(free: 27 * gb, total: 256 * gb))
    }

    @Test func warnsOnceUntilSpaceComesBack() {
        var watch = LowSpace.Watch()
        let answers = [28, 25, 31, 40, 29].map { watch.shouldWarn(free: Int64($0) * gb, total: 926 * gb) }
        // Warns at 28, not again at 25 or just above the line at 31; 40 is back, so 29 warns again.
        #expect(answers == [true, false, false, false, true])
    }
}
