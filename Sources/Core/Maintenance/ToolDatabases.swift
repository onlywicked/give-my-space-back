import Foundation
import Platform

/// SQLite databases AI tools keep, which grow with logs and chats and never shrink after rows are deleted. Compacted with
/// `VACUUM` only while the tool is closed.
enum ToolDatabases {
    struct Tool {
        let name: String
        /// Folders in the home folder whose `.sqlite` and `.db` files belong to the tool.
        let folders: [String]
        /// Exact files, like Cursor's settings database.
        let files: [String]
        /// Command names (`ps`) and bundle ids of the tool's programs; while any runs, its databases are left alone.
        let commands: Set<String>
        let bundleIDs: Set<String>
    }

    static let tools = [
        Tool(name: "Codex", folders: [".codex", ".codex/sqlite"], files: [], commands: ["codex"], bundleIDs: ["com.openai.codex"]),
        Tool(
            name: "OpenCode", folders: [], files: [".local/share/opencode/opencode.db"], commands: ["opencode"], bundleIDs: []),
        Tool(
            name: "Cursor", folders: [], files: ["Library/Application Support/Cursor/User/globalStorage/state.vscdb"],
            commands: ["cursor-agent"], bundleIDs: ["com.todesktop.230313mzl4w4u92"]),
    ]

    /// Less than this is not worth a rewrite of the file.
    static let worthIt: Int64 = 10_000_000

    static func databases(of tool: Tool, home: URL) -> [URL] {
        let fm = FileManager.default
        var found = tool.files.map { home.appendingPathComponent($0) }.filter { fm.fileExists(atPath: $0.path) }
        for folder in tool.folders {
            let url = home.appendingPathComponent(folder, isDirectory: true)
            let names = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
            found += names.filter { $0.hasSuffix(".sqlite") || $0.hasSuffix(".db") }.map { url.appendingPathComponent($0) }
        }
        return found
    }

    static func isRunning(_ tool: Tool, _ env: MaintenanceEnvironment) -> Bool {
        !env.runningCommands().isDisjoint(with: tool.commands) || !env.runningBundleIDs().isDisjoint(with: tool.bundleIDs)
    }

    /// Each tool's databases with at least `worthIt` free.
    static func candidates(_ env: MaintenanceEnvironment) -> [(tool: Tool, db: URL, free: Int64)] {
        tools.flatMap { tool in
            databases(of: tool, home: env.home).compactMap { db in
                guard let free = DatabaseTasks.reclaimable(db), free >= worthIt else { return nil }
                return (tool, db, free)
            }
        }
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        if tools.allSatisfy({ databases(of: $0, home: env.home).isEmpty }) { return .skip("None found") }
        let found = candidates(env)
        if found.isEmpty { return .skip("Not needed now") }
        let closed = found.filter { !isRunning($0.tool, env) }
        guard !closed.isEmpty else {
            let names = Array(Set(found.map(\.tool.name))).sorted().joined(separator: " and ")
            return .skip("Quit \(names) first")
        }
        let total = closed.reduce(Int64(0)) { $0 + $1.free }
        return .ready(note: "Frees \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
    }

    /// Checks again that each tool is closed right before its databases are compacted.
    static func compact(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        var freed: Int64 = 0
        var failed: [String] = []
        for item in candidates(env) where !isRunning(item.tool, env) {
            if DatabaseTasks.sqlite(item.db, "PRAGMA wal_checkpoint(TRUNCATE); VACUUM;") != nil,
                let after = DatabaseTasks.reclaimable(item.db)
            {
                freed += max(0, item.free - after)
            } else {
                failed.append(item.tool.name)
            }
        }
        let summary = "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))"
        guard failed.isEmpty else {
            return MaintenanceResult(
                taskID: taskID, succeeded: false, message: "Could not compact \(Set(failed).sorted().joined(separator: " and "))")
        }
        return MaintenanceResult(taskID: taskID, succeeded: true, message: summary)
    }

    /// Names of running commands, from `ps`.
    static func runningCommandsLive() -> Set<String> {
        guard let result = ProcessRunner.run("/bin/ps", ["-axo", "comm="], timeout: 10), result.status == 0 else { return [] }
        return Set(result.output.split(whereSeparator: \.isNewline).map { URL(fileURLWithPath: String($0)).lastPathComponent.lowercased() })
    }
}
