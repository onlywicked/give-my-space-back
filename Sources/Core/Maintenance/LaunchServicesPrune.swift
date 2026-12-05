import Foundation
import Platform

/// Removes Launch Services entries for apps that were deleted, instead of resetting the whole database.
public enum LaunchServicesPrune {
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// App paths in an `lsregister -dump` whose bundle is gone, first-seen order, each once. Apps on `/Volumes/` are never
    /// listed: a disk that is not connected is not a deleted app.
    public static func missingApps(inDump dump: String, exists: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        var missing: [String] = []
        for line in dump.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("path:") else { continue }
            var path = trimmed.dropFirst("path:".count).trimmingCharacters(in: .whitespaces)
            if let marker = path.range(of: " (0x", options: .backwards) { path = String(path[..<marker.lowerBound]) }
            guard path.hasSuffix(".app"), path.hasPrefix("/"), !path.hasPrefix("/Volumes/"), seen.insert(path).inserted else { continue }
            if !exists(path) { missing.append(path) }
        }
        return missing
    }

    /// True only when nothing is at `path`. A path behind a folder that cannot be opened is not absent.
    static func isAbsent(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && errno == ENOENT
    }

    /// Lists registered apps and unregisters the ones whose bundle no longer exists.
    static func run(taskID: String) -> MaintenanceResult {
        guard let dump = ProcessRunner.run(lsregister, ["-dump"]), dump.status == 0 else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not read the Launch Services database")
        }
        return prune(dump: dump.output, taskID: taskID, absent: isAbsent) { ProcessRunner.run(lsregister, ["-u", $0])?.status == 0 }
    }

    /// Each app is checked again right before it is unregistered, so one that came back meanwhile stays.
    static func prune(dump: String, taskID: String, absent: (String) -> Bool, unregister: (String) -> Bool) -> MaintenanceResult {
        var removed = 0
        var failed = 0
        for path in missingApps(inDump: dump, exists: { !absent($0) }) where absent(path) {
            if unregister(path) { removed += 1 } else { failed += 1 }
        }
        let summary = "Removed \(removed) deleted \(removed == 1 ? "app" : "apps")"
        return MaintenanceResult(
            taskID: taskID, succeeded: failed == 0, message: failed == 0 ? summary : "\(summary); \(failed) could not be removed")
    }
}
