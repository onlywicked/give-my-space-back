import Foundation
import TestSupport
import Testing

@testable import Maintenance

/// What Xcode, Parallels, Time Machine and Codex print, broken at random, never crashes Optimize's checks.
@Suite struct MaintenanceFuzzTests {
    @Test func brokenToolOutputNeverCrashes() {
        let runtimes = """
            {"A": {"identifier": "A", "platformIdentifier": "com.apple.platform.iphonesimulator", "version": "17.5",
             "lastUsedAt": "2026-05-01T10:00:00Z", "deletable": true, "sizeBytes": 8000000000, "state": "Ready"}}
            """
        let machines = #"[{"ID": "{1}", "Name": "Windows 11", "State": "stopped", "Home": "/Users/me/Parallels/Windows 11.pvm/"}]"#
        let snapshots = "Snapshots for disk /:\ncom.apple.TimeMachine.2026-11-30-101500.local\n"
        var fuzz = Fuzz()
        let now = Date()
        for _ in 0..<Fuzz.rounds * 3 {
            _ = SimulatorRuntimes.unused(in: fuzz.mutate(runtimes), now: now)
            _ = Parallels.machines(in: fuzz.bool() ? fuzz.mutate(machines) : fuzz.string())
            _ = LocalSnapshots.timeMachineDates(in: fuzz.mutate(snapshots))
            _ = CodexChats.supportsDelete(help: fuzz.string())
            _ = CodexChats.projectIsGone(fuzz.path(under: fuzz.pick(["", "/Volumes/x", "/Users/me"])))
        }
    }
}
