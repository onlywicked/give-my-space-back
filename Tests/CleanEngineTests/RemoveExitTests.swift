import CleanEngine
import Testing

@Suite struct RemoveExitTests {
    @Test func exitFailsWhenNothingRemoved() {
        let skipped = RemovalOutcome(
            findingID: "a", path: "/x", status: .skipped, reason: "in-use", trashURL: nil, bytesFreedNow: 0, dryRun: false)
        let trashed = RemovalOutcome(
            findingID: "b", path: "/y", status: .trashed, reason: nil, trashURL: "/t", bytesFreedNow: 0, dryRun: false)
        let failed = RemovalOutcome(
            findingID: "c", path: "/z", status: .skipped, reason: "could not remove: denied", trashURL: nil, bytesFreedNow: 0, dryRun: false
        )
        #expect(RemoveExit.failed(outcomes: [skipped], unknownIDs: []))
        #expect(!RemoveExit.failed(outcomes: [skipped, trashed], unknownIDs: []))
        #expect(RemoveExit.failed(outcomes: [trashed, failed], unknownIDs: []))
        #expect(RemoveExit.failed(outcomes: [trashed], unknownIDs: ["q"]))
    }
}
