import Foundation
import Platform

/// Parallels Desktop's virtual machines. Their disks grow as the guest writes and never shrink on their own; Parallels'
/// own `prl_disk_tool compact` gives back the blocks the guest freed. Only machines that are shut down are compacted.
enum Parallels {
    static let prlctl = "/Applications/Parallels Desktop.app/Contents/MacOS/prlctl"
    static let diskTool = "/Applications/Parallels Desktop.app/Contents/MacOS/prl_disk_tool"

    struct Machine: Equatable {
        let name: String
        let state: String
        /// Paths of its hard disks (`.hdd` folders); CD and DVD images are left out.
        let disks: [String]
        /// Running, paused and suspended machines have their disk in use and are never touched.
        var isShutDown: Bool { state == "stopped" }
    }

    /// Reads `prlctl list --all --info --json`; nil when it is not that list.
    static func machines(in output: String) -> [Machine]? {
        guard let list = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [[String: Any]] else { return nil }
        return list.compactMap { entry in
            guard let name = entry["Name"] as? String, let state = (entry["State"] ?? entry["status"]) as? String else { return nil }
            let hardware = entry["Hardware"] as? [String: Any] ?? [:]
            let disks = hardware.keys.filter { $0.hasPrefix("hdd") }.sorted().compactMap { key -> String? in
                let disk = hardware[key] as? [String: Any]
                return disk?["image"] as? String
            }
            return Machine(name: name, state: state.lowercased(), disks: disks)
        }
    }

    static func listLive() -> String? {
        guard let result = ProcessRunner.run(prlctl, ["list", "--all", "--info", "--json"], timeout: 30), result.status == 0 else {
            return nil
        }
        return result.output
    }

    static func compactLive(_ disk: String) -> Bool {
        ProcessRunner.run(diskTool, ["compact", "--hdd", disk], timeout: 3 * 3_600)?.status == 0
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let output = env.parallelsMachines(), let machines = machines(in: output) else {
            return .skip("Could not list the machines")
        }
        if machines.isEmpty { return .skip("None found") }
        let shutDown = machines.filter { $0.isShutDown && !$0.disks.isEmpty }.count
        return shutDown == 0 ? .skip("Shut down a machine in Parallels first") : .found("\(shutDown) shut down")
    }

    /// Lists the machines again right before, so one started since the check is skipped, then compacts each disk and
    /// measures it before and after.
    static func reclaim(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard let output = env.parallelsMachines(), let machines = machines(in: output) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not list the machines")
        }
        var freed: Int64 = 0
        for machine in machines where machine.isShutDown {
            for disk in machine.disks {
                let url = URL(fileURLWithPath: disk)
                let before = Sizer.allocatedBytes(of: url)
                guard env.compactDisk(disk) else {
                    return MaintenanceResult(taskID: taskID, succeeded: false, message: "Parallels could not compact \(machine.name)")
                }
                freed += max(0, before - Sizer.allocatedBytes(of: url))
            }
        }
        let message = freed > 0 ? "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))" : "Nothing to free"
        return MaintenanceResult(taskID: taskID, succeeded: true, message: message)
    }
}
