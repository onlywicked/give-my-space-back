import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct ParallelsTests {
    private func list(_ machines: [(name: String, status: String, disk: String)]) -> String {
        let entries = machines.map { machine in
            """
            {"ID": "{\(UUID().uuidString)}", "Name": "\(machine.name)", "State": "\(machine.status)",
             "Home": "\(URL(fileURLWithPath: machine.disk).deletingLastPathComponent().path)/",
             "Hardware": {"hdd0": {"enabled": true, "image": "\(machine.disk)", "size": "65536Mb"}, "cdrom0": {"image": "/x.iso"}}}
            """
        }
        return "[" + entries.joined(separator: ",") + "]"
    }

    @Test func readsTheDisksOfShutDownMachinesOnly() throws {
        let output = list([
            ("Windows 11", "stopped", "/Users/me/Parallels/Windows 11.pvm/harddisk.hdd"),
            ("Ubuntu", "running", "/Users/me/Parallels/Ubuntu.pvm/harddisk.hdd"),
            ("macOS", "suspended", "/Users/me/Parallels/macOS.pvm/harddisk.hdd"),
        ])
        let machines = try #require(Parallels.machines(in: output))
        #expect(machines.map(\.name) == ["Windows 11", "Ubuntu", "macOS"])
        #expect(machines.filter(\.isShutDown).map(\.name) == ["Windows 11"], "running and suspended machines are never touched")
        #expect(machines[0].disks == ["/Users/me/Parallels/Windows 11.pvm/harddisk.hdd"], "only hard disks, never CD images")
        #expect(Parallels.machines(in: "not json") == nil)
    }

    @Test func checkCountsShutDownMachinesAndSaysWhenNoneAre() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "reclaim-parallels-space" })
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.parallelsMachines = { self.list([("A", "stopped", "/a.hdd"), ("B", "stopped", "/b.hdd"), ("C", "running", "/c.hdd")]) }
        #expect(MaintenanceChecks.check(task, env) == .found("2 shut down"))
        env.parallelsMachines = { self.list([("C", "running", "/c.hdd")]) }
        #expect(MaintenanceChecks.check(task, env) == .skip("Shut down a machine in Parallels first"))
        env.parallelsMachines = { "[]" }
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
        env.parallelsMachines = { nil }
        #expect(MaintenanceChecks.check(task, env) == .skip("Could not list the machines"))
        env.exists = { _ in false }
        #expect(MaintenanceChecks.check(task, env) == .skip("Not available on this Mac"))
    }

    @Test func compactsEachShutDownDiskAndSaysHowMuchWasFreed() throws {
        let temp = try TempDir()
        let windows = try temp.write("Parallels/Windows.pvm/harddisk.hdd/data.hds", String(repeating: "x", count: 3_000_000))
        let running = try temp.write("Parallels/Ubuntu.pvm/harddisk.hdd/data.hds", String(repeating: "x", count: 1_000_000))
        let compacted = LockedArray<String?>([nil])
        let task = try #require(MaintenanceTask.all.first { $0.id == "reclaim-parallels-space" })
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.parallelsMachines = {
            self.list([
                ("Windows", "stopped", windows.deletingLastPathComponent().path),
                ("Ubuntu", "running", running.deletingLastPathComponent().path),
            ])
        }
        env.compactDisk = { disk in
            compacted.set(0, disk)
            try? Data(count: 1_000_000).write(to: URL(fileURLWithPath: disk).appendingPathComponent("data.hds"))
            return true
        }

        let result = Parallels.reclaim(taskID: task.id, env)
        #expect(compacted.values == [windows.deletingLastPathComponent().path], "only the shut-down machine")
        #expect(result.succeeded)
        #expect(result.message == "Freed 2 MB")
    }

    @Test func aFailedCompactIsReported() throws {
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.parallelsMachines = { self.list([("A", "stopped", "/nowhere/a.hdd")]) }
        env.compactDisk = { _ in false }
        let result = Parallels.reclaim(taskID: "reclaim-parallels-space", env)
        #expect(!result.succeeded)
        #expect(result.message == "Parallels could not compact A")
    }

    @Test func testsNeverReachTheRealParallels() {
        var env = MaintenanceEnvironment.live
        env = MaintenanceEnvironment(
            home: env.home, userDir: nil, uid: env.uid, trash: env.trash, runningBundleIDs: { [] }, memoryPressureNormal: { true },
            exists: { _ in true }, unload: { _ in }, loginItems: { .items([]) }, removeLoginItems: { _ in 0 }, spotlight: { .answers })
        #expect(env.parallelsMachines() == nil, "an environment made in a test lists no machines")
        #expect(!env.compactDisk("/a.hdd"))
    }
}
