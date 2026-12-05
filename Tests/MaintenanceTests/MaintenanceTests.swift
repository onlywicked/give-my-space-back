import Foundation
import TestSupport
import Testing

@testable import Maintenance

@Suite struct MaintenanceTests {
    @Test func everyTaskRunsAnExistingProgram() {
        for task in MaintenanceTask.all where task.requires.map({ FileManager.default.isExecutableFile(atPath: $0) }) ?? true {
            for command in task.commands {
                #expect(FileManager.default.isExecutableFile(atPath: command[0]), "\(task.id): \(command[0])")
            }
        }
    }

    @Test func idsAreUniqueAndCopyIsPlain() {
        let ids = MaintenanceTask.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for task in MaintenanceTask.all {
            #expect(!task.title.isEmpty && !task.detail.isEmpty)
            #expect(!task.detail.contains("\u{2014}") && !task.title.contains("\u{2014}"))
        }
    }

    @Test func everyAdminTaskRunsExactlyTheCommandsItListsThroughTheHelper() throws {
        let dir = try TempDir()
        var env = MaintenanceEnvironment.live
        env.localSnapshots = { "com.apple.TimeMachine.2026-11-28-101530.local\n" }
        for task in MaintenanceTask.all where task.needsAdmin {
            let output = HelperShell.helper(MaintenanceRunner.helperCommand(for: task, env), root: dir.url, home: dir.url)
            let ran = output.split(separator: "\n").filter { $0.hasPrefix("RUN ") }.map { String($0.dropFirst(4)) }
            let listed =
                task.job == .deleteLocalSnapshots
                ? ["/usr/bin/tmutil deletelocalsnapshots 2026-11-28-101530"]
                : task.commands.map { $0.joined(separator: " ").replacingOccurrences(of: String(getuid()), with: "UID") }
            #expect(ran.map { $0.replacingOccurrences(of: String(getuid()), with: "UID") } == listed, "\(task.id)")
            #expect(output.contains("OK \(task.id)"), "\(task.id): \(output)")
        }
        #expect(HelperShell.helper(["task", "rm-everything"], root: dir.url, home: dir.url) == "FAIL rm-everything\n")
        #expect(
            HelperShell.helper(["task", "delete-local-snapshots", "2026; rm -rf /"], root: dir.url, home: dir.url)
                == "FAIL delete-local-snapshots\n", "only a snapshot date reaches tmutil")
    }

    @Test func adminTasksReportEachTaskSeparately() {
        let failing = MaintenanceTask(id: "fails", title: "Fails", detail: "x", needsAdmin: true, commands: [["/usr/bin/true"]])
        let passing = MaintenanceTask(id: "passes", title: "Passes", detail: "x", needsAdmin: true, commands: [["/usr/bin/true"]])
        let results = MaintenanceRunner.adminResults(output: "FAIL fails\nOK passes\n", tasks: [failing, passing])

        #expect(results.first { $0.taskID == "fails" }?.succeeded == false)
        #expect(results.first { $0.taskID == "passes" }?.succeeded == true, "later tasks still run and report")
        #expect(MaintenanceRunner.adminResults(output: "", tasks: [passing]).first?.succeeded == false, "no report means not done")
    }

    @Test func userTasksNeverNeedAdmin() {
        let userTasks = MaintenanceTask.all.filter { !$0.needsAdmin }
        #expect(!userTasks.isEmpty)
        #expect(userTasks.allSatisfy { task in task.commands.allSatisfy { !$0.contains("sudo") } })
    }

    @Test func everyTaskSaysWhatItIsCheckingInItsOwnWords() {
        for task in MaintenanceTask.all {
            #expect(!task.checking.hasPrefix("Checking \(task.title.prefix(1).lowercased())"), "\(task.id) has its own phrase")
        }
        #expect(Set(MaintenanceTask.all.map(\.checking)).count == MaintenanceTask.all.count, "no two read the same")
    }
}
