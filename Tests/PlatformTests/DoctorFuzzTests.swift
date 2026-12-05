import TestSupport
import Testing

@testable import Platform

/// Doctor's report for any readings, including ones that cannot happen: negative sizes, more free than total, a broken
/// leftovers file. It never crashes, and every problem it reports has words to show.
@Suite struct DoctorFuzzTests {
    @Test func anyReadingsGiveAReport() {
        var fuzz = Fuzz(seed: 67)
        let sizes: [Int64] = [-1, 0, 1, 999, 30_000_000_000, 1_000_000_000_000, .max, .min]
        for _ in 0..<Fuzz.rounds * 5 {
            let input = Doctor.Input(
                totalBytes: fuzz.pick(sizes), freeBytes: fuzz.pick(sizes), trashBytes: fuzz.bool() ? fuzz.pick(sizes) : nil,
                fullDiskAccess: fuzz.bool(), uptimeDays: fuzz.pick([-3, 0, 1, 30, 400, .max]),
                logEntries: fuzz.bool() ? fuzz.pick([-1, 0, 10_000_000]) : nil, rulesLoaded: fuzz.pick([-1, 0, 300]),
                rulesBroken: fuzz.pick([-1, 0, 2]), neverCleanItems: fuzz.bool() ? fuzz.int(-1..<9) : nil,
                leftoversProblem: fuzz.bool() ? fuzz.string(maxPieces: 4) : nil)
            let report = Doctor.report(input)
            #expect(report.issues.allSatisfy { !$0.title.isEmpty })
            #expect(!report.markdown(version: "1.0").isEmpty)
        }
    }
}
