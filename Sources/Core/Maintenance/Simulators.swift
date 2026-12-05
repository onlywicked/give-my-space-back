import Foundation
import Platform

/// Xcode's simulators, through its own `simctl`.
enum Simulators {
    static let simctl = "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl"

    /// How many simulators no installed runtime can run; nil when `simctl` gave no list.
    static func unavailableCount() -> Int? {
        guard let result = ProcessRunner.run(simctl, ["list", "devices", "unavailable", "-j"]), result.status == 0 else { return nil }
        return count(inList: Data(result.output.utf8))
    }

    /// Counts the devices in `simctl list devices -j` output.
    static func count(inList json: Data) -> Int? {
        guard let list = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
            let runtimes = list["devices"] as? [String: [Any]]
        else { return nil }
        return runtimes.values.reduce(0) { $0 + $1.count }
    }
}

/// Simulator runtimes, the disk images of each iOS, watchOS, tvOS and visionOS version Xcode downloaded. Xcode's own
/// `simctl runtime delete` removes one; its devices then become unavailable and go with "Remove unavailable simulators".
enum SimulatorRuntimes {
    struct Runtime: Equatable {
        let id: String
        let platform: String
        let version: String
        let lastUsed: Date?
        let bytes: Int64
    }

    static let unusedFor: TimeInterval = 90 * 86_400

    static func listLive() -> String? {
        guard let result = ProcessRunner.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60), result.status == 0 else {
            return nil
        }
        return result.output
    }

    static func deleteLive(_ id: String) -> Bool {
        ProcessRunner.run("/usr/bin/xcrun", ["simctl", "runtime", "delete", id], timeout: 600)?.status == 0
    }

    /// Runtimes Xcode allows to delete, not used for three months (or never), and never the newest of their platform:
    /// that is the one new simulators get. Nil when the list cannot be read.
    static func unused(in output: String, now: Date) -> [Runtime]? {
        guard let list = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: [String: Any]] else { return nil }
        let dates = ISO8601DateFormatter()
        let runtimes = list.compactMap { id, entry -> Runtime? in
            guard entry["deletable"] as? Bool == true, let platform = entry["platformIdentifier"] as? String,
                let version = entry["version"] as? String
            else { return nil }
            let used = (entry["lastUsedAt"] as? String).flatMap(dates.date(from:))
            return Runtime(
                id: id, platform: platform, version: version, lastUsed: used, bytes: (entry["sizeBytes"] as? NSNumber)?.int64Value ?? 0)
        }
        let all = list.compactMap { _, entry -> (String, String)? in
            guard let platform = entry["platformIdentifier"] as? String, let version = entry["version"] as? String else { return nil }
            return (platform, version)
        }
        let newest = Dictionary(grouping: all, by: \.0).mapValues { versions in
            versions.map(\.1).max { $0.compare($1, options: .numeric) == .orderedAscending }
        }
        return runtimes.filter { runtime in
            newest[runtime.platform] != runtime.version
                && (runtime.lastUsed.map { now.timeIntervalSince($0) >= unusedFor } ?? true)
        }
        .sorted { $0.id < $1.id }
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let output = env.simulatorRuntimes(), let unused = unused(in: output, now: env.now()) else {
            return .skip("Could not list the runtimes")
        }
        return unused.isEmpty ? .skip("None found") : .found("\(unused.count) found")
    }

    /// Lists them again right before, deletes each with Xcode's own command, then checks each is gone.
    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard let output = env.simulatorRuntimes(), let unused = unused(in: output, now: env.now()) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not list the runtimes")
        }
        guard !unused.isEmpty else { return MaintenanceResult(taskID: taskID, succeeded: true, message: "None found") }
        for runtime in unused where !env.deleteSimulatorRuntime(runtime.id) {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Xcode could not remove runtime \(runtime.version)")
        }
        let left = env.simulatorRuntimes().flatMap { after in unused.filter { after.contains("\"\($0.id)\"") } } ?? unused
        if !left.isEmpty {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Xcode left \(left.count) of them")
        }
        let freed = unused.reduce(Int64(0)) { $0 + $1.bytes }
        return MaintenanceResult(
            taskID: taskID, succeeded: true, message: "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))")
    }
}
