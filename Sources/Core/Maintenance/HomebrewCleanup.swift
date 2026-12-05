import Foundation
import Platform

/// Old versions of Homebrew formulae and casks, the ones a newer install left behind. Homebrew lists them itself with
/// `brew cleanup --dry-run` and removes them with `brew cleanup <name>`, which keeps pinned and linked versions.
enum HomebrewCleanup {
    static let brew =
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        ?? "/opt/homebrew/bin/brew"

    struct OldVersion: Equatable {
        let name: String
        let version: String
        let path: String
    }

    /// The `Would remove:` lines that name a version folder in `Cellar` or `Caskroom`. Downloads, Homebrew's own Ruby
    /// and temporary files in the same list are left out: they are not old versions.
    static func oldVersions(in dryRun: String) -> [OldVersion] {
        dryRun.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("Would remove: ") else { return nil }
            var path = String(line.dropFirst("Would remove: ".count))
            if let open = path.range(of: " (", options: .backwards) { path = String(path[..<open.lowerBound]) }
            let parts = path.split(separator: "/").map(String.init)
            guard let kind = parts.lastIndex(where: { $0 == "Cellar" || $0 == "Caskroom" }), parts.count == kind + 3 else {
                return nil
            }
            return OldVersion(name: parts[kind + 1], version: parts[kind + 2], path: path)
        }
    }

    static func dryRunLive() -> String? {
        guard let result = ProcessRunner.run(brew, ["cleanup", "--dry-run"], environment: environment, timeout: 300),
            result.status == 0
        else { return nil }
        return result.output
    }

    static func cleanupLive(_ names: [String]) -> Bool {
        ProcessRunner.run(brew, ["cleanup"] + names, environment: environment, timeout: 1_800)?.status == 0
    }

    /// Never updates Homebrew itself on the way.
    private static var environment: [String: String] {
        ProcessInfo.processInfo.environment.merging(["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1"]) { $1 }
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let output = env.homebrewDryRun() else { return .skip("Could not ask Homebrew") }
        let count = oldVersions(in: output).count
        return count == 0 ? .skip("None found") : .found(count == 1 ? "1 old version" : "\(count) old versions")
    }

    /// Asks Homebrew again right before, cleans up only the formulae and casks that have old versions, then checks that
    /// each of those folders is gone.
    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard let output = env.homebrewDryRun() else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not ask Homebrew")
        }
        let old = oldVersions(in: output)
        guard !old.isEmpty else { return MaintenanceResult(taskID: taskID, succeeded: true, message: "None found") }
        let before = old.reduce(Int64(0)) { $0 + Sizer.allocatedBytes(of: URL(fileURLWithPath: $1.path)) }
        var names: [String] = []
        for version in old where !names.contains(version.name) { names.append(version.name) }
        guard env.homebrewCleanup(names) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Homebrew could not clean up")
        }
        let left = old.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !left.isEmpty {
            let count = left.count == 1 ? "1 old version" : "\(left.count) old versions"
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Homebrew left \(count)")
        }
        return MaintenanceResult(
            taskID: taskID, succeeded: true, message: "Freed \(ByteCountFormatter.string(fromByteCount: before, countStyle: .file))")
    }
}
