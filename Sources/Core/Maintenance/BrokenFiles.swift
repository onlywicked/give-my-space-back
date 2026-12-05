import Foundation
import Platform

/// Your background services (`~/Library/LaunchAgents`) whose program no longer exists.
enum BrokenLaunchAgents {
    static func folder(_ env: MaintenanceEnvironment) -> URL { env.home.appendingPathComponent("Library/LaunchAgents", isDirectory: true) }

    /// A service is broken only when its program path is absolute and nothing is there. A program on a disk that is not
    /// connected is left alone.
    static func find(_ env: MaintenanceEnvironment) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(env).path)) ?? []
        return names.sorted().filter { $0.hasSuffix(".plist") }.map { folder(env).appendingPathComponent($0) }.filter(isBroken)
    }

    static func isBroken(_ plist: URL) -> Bool {
        guard let data = try? Data(contentsOf: plist),
            let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let program = (job["Program"] as? String) ?? (job["ProgramArguments"] as? [String])?.first
        else { return false }
        return isGone(program)
    }

    /// True when an absolute path points at nothing. A path on a disk that is not connected is not gone.
    static func isGone(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.first == "Volumes", parts.count > 1, !FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])") { return false }
        return LaunchServicesPrune.isAbsent(path)
    }

    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        moveToTrash(find(env), taskID: taskID, env) { env.unload($0) }
    }
}

/// Preference files in `~/Library/Preferences` that are not valid property lists. macOS's own global and login window
/// files are never touched, and an empty file is left for its app to write again.
enum CorruptPreferences {
    static let neverTouch: Set<String> = [".GlobalPreferences.plist", "loginwindow.plist"]

    /// Preference files, and the recent-items lists macOS keeps for each app (`.sfl2` to `.sfl4`), which are property
    /// lists too.
    static func find(_ env: MaintenanceEnvironment) -> [URL] {
        let folder = env.home.appendingPathComponent("Library/Preferences", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let preferences = names.sorted()
            .filter { $0.hasSuffix(".plist") && !neverTouch.contains($0) }
            .map { folder.appendingPathComponent($0) }
        let lists = env.home.appendingPathComponent("Library/Application Support/com.apple.sharedfilelist", isDirectory: true)
        let enumerator = FileManager.default.enumerator(at: lists, includingPropertiesForKeys: nil)
        let shared = (enumerator?.allObjects as? [URL] ?? []).filter { ["sfl2", "sfl3", "sfl4"].contains($0.pathExtension) }
            .sorted { $0.path < $1.path }
        return (preferences + shared).filter(isCorrupt)
    }

    static func isCorrupt(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return false }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil
    }

    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        moveToTrash(find(env), taskID: taskID, env) { _ in }
    }
}

/// Moves each file to the Trash after `prepare`, counting what moved.
private func moveToTrash(_ files: [URL], taskID: String, _ env: MaintenanceEnvironment, prepare: (URL) -> Void) -> MaintenanceResult {
    var failed = 0
    for file in files {
        prepare(file)
        do { _ = try env.trash.move(file) } catch { failed += 1 }
    }
    let moved = files.count - failed
    let summary = "Moved \(moved) to the Trash"
    return MaintenanceResult(
        taskID: taskID, succeeded: failed == 0, message: failed == 0 ? summary : "\(summary); \(failed) could not be moved")
}
