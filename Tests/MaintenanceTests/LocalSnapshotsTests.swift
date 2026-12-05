import Foundation
import Testing

@testable import Maintenance

@Suite struct LocalSnapshotsTests {
    @Test func onlyTimeMachineSnapshotsAreCountedAndRemoved() throws {
        let list = """
            Snapshots for volume group containing disk /:
            com.apple.os.update-60587424F5399FC05D957DF05B4D2F65543462495C77AEF520F790FBB57CB212
            com.apple.TimeMachine.2026-11-28-101530.local
            com.apple.os.update-MSUPrepareUpdate
            com.apple.TimeMachine.2026-11-29-091200.local
            """
        var env = MaintenanceEnvironment.live
        env.localSnapshots = { list }
        let task = try #require(MaintenanceTask.all.first { $0.id == "delete-local-snapshots" })

        #expect(MaintenanceChecks.check(task, env) == .found("2 found"))
        let command = MaintenanceRunner.helperCommand(for: task, env)
        #expect(command == ["task", "delete-local-snapshots", "2026-11-28-101530", "2026-11-29-091200"])
        #expect(!command.joined().contains("os.update"), "macOS update snapshots are never touched")

        env.localSnapshots = { "Snapshots for volume group containing disk /:\ncom.apple.os.update-MSUPrepareUpdate\n" }
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
        env.localSnapshots = { nil }
        #expect(MaintenanceChecks.check(task, env) == .skip("Could not list the snapshots"))
    }
}
