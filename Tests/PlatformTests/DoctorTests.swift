import Foundation
import Testing

@testable import Platform

@Suite struct DoctorTests {
    private let healthy = Doctor.Input(
        totalBytes: 1_000_000_000_000, freeBytes: 400_000_000_000, trashBytes: 1_000_000_000, fullDiskAccess: true, uptimeDays: 3,
        logEntries: 214, rulesLoaded: 103, rulesBroken: 0, neverCleanItems: 3)

    @Test func aHealthyMacHasNothingToLookAt() {
        let report = Doctor.report(healthy)
        #expect(report.issues.isEmpty)
        #expect(report.fine == ["The operations log has 214 entries", "103 rules loaded, none broken", "The Never Clean list has 3 items"])
    }

    @Test func eachProblemIsSaidOnceWithWhatToDo() {
        var input = healthy
        input.freeBytes = 64_000_000_000
        input.trashBytes = 9_400_000_000
        input.fullDiskAccess = false
        input.uptimeDays = 41
        input.rulesBroken = 2

        let report = Doctor.report(input)

        #expect(
            report.issues.map(\.title) == [
                "Disk is 94% full", "The Trash holds 9.4 GB", "Disk Access is off", "macOS has been running for 41 days",
                "2 rules could not be read",
            ])
        #expect(report.issues.first?.action == .openClean && report.issues.first?.severe == true)
        #expect(!report.fine.contains { $0.contains("rules") })
    }

    @Test func theReportIsMarkdownWithNoPaths() {
        var input = healthy
        input.uptimeDays = 41
        let text = Doctor.report(input).markdown(version: "1.2")
        #expect(text.hasPrefix("# GiveMySpaceBack Doctor\n"))
        #expect(text.contains("- [ ] macOS has been running for 41 days") && text.contains("- [x] 103 rules loaded, none broken"))
        #expect(!text.contains("/Users/") && !text.contains("~/"))
    }
}
