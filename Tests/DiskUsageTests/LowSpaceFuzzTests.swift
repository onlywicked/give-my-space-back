import TestSupport
import Testing

@testable import DiskUsage

/// The low-space warning, over any run of free-space readings: it warns only while space is low, and once for each drop
/// below the line, however long space hovers around it.
@Suite struct LowSpaceFuzzTests {
    @Test func warnsOnlyWhenLowAndOncePerDrop() {
        var fuzz = Fuzz(seed: 61)
        for _ in 0..<Fuzz.rounds {
            let total = Int64(fuzz.pick([0, 1, 50_000_000_000, 250_000_000_000, 1_000_000_000_000, Int(Int64.max / 4)]))
            var watch = LowSpace.Watch()
            var recoveredSinceWarning = true
            for _ in 0..<50 {
                let free = fuzz.int(0..<4) == 0 ? Int64(fuzz.int(-5..<5)) : Int64(fuzz.int(0..<Int(max(1, min(total, 1 << 50)))))
                if free >= LowSpace.line(total: total) + LowSpace.margin { recoveredSinceWarning = true }
                let warned = watch.shouldWarn(free: free, total: total)
                if warned {
                    #expect(LowSpace.isLow(free: free, total: total), "warned with space to spare")
                    #expect(recoveredSinceWarning, "warned twice for one drop")
                    recoveredSinceWarning = false
                }
            }
        }
    }
}
