import Foundation
import Platform

/// The shared package caches of npm and pnpm. Each tool's own command removes only what no project uses any more:
/// `npm cache verify` drops cache data its index no longer points to, and `pnpm store prune` drops packages no project
/// on this Mac links to. Neither runs while an npm or pnpm command is working.
enum PackageStores {
    struct Tool: Equatable {
        let name: String
        let command: String
        let arguments: [String]
    }

    /// npm and pnpm, where they are installed.
    static func tools(_ env: MaintenanceEnvironment) -> [Tool] {
        var tools: [Tool] = []
        if let npm = env.locateCommand("npm") { tools.append(Tool(name: "npm", command: npm, arguments: ["cache", "verify"])) }
        if let pnpm = env.locateCommand("pnpm") { tools.append(Tool(name: "pnpm", command: pnpm, arguments: ["store", "prune"])) }
        return tools
    }

    /// The tool whose command is working right now, read from command lines: npm and pnpm run as `node`. `npm exec`, the
    /// long-running servers `npx` starts, runs from its own folder and never touches the cache, so it does not count.
    static func busy(_ tools: [Tool], _ env: MaintenanceEnvironment) -> Tool? {
        let lines = env.runningCommandLines()
        return tools.first { tool in
            lines.contains { line in
                let words = line.split(separator: " ").map(String.init)
                guard
                    let index = words.firstIndex(where: { word in
                        let name = URL(fileURLWithPath: word).lastPathComponent
                        return name == tool.name || name == "\(tool.name)-cli.js" || name == "\(tool.name).cjs"
                    })
                else { return false }
                return !(tool.name == "npm" && words.dropFirst(index + 1).first == "exec")
            }
        }
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        let tools = tools(env)
        guard !tools.isEmpty else { return .skip("Not available on this Mac") }
        if let tool = busy(tools, env) { return .skip("Wait for \(tool.name) to finish") }
        return .ready(note: tools.map(\.name).joined(separator: " and "))
    }

    /// Runs each tool's own command and says how much its cache shrank.
    static func prune(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        let tools = tools(env)
        if let tool = busy(tools, env) {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Wait for \(tool.name) to finish")
        }
        var freed: Int64 = 0
        for tool in tools {
            let cache = env.packageCache(tool.name)
            let before = cache.map { Sizer.allocatedBytes(of: $0) } ?? 0
            guard env.runPackageCommand(tool.command, tool.arguments) else {
                return MaintenanceResult(taskID: taskID, succeeded: false, message: "\(tool.name) could not clean its cache")
            }
            freed += max(0, before - (cache.map { Sizer.allocatedBytes(of: $0) } ?? 0))
        }
        let message = freed > 0 ? "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))" : "Nothing to free"
        return MaintenanceResult(taskID: taskID, succeeded: true, message: message)
    }

    /// Runs a Node.js command found outside the PATH an app gets: its own folder goes first, so `node` is found next to it.
    static func runLive(_ command: String, _ arguments: [String]) -> Bool {
        var environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: command).deletingLastPathComponent().path
        environment["PATH"] = ([folder] + CommandSearch.systemFolders + [environment["PATH"] ?? ""]).joined(separator: ":")
        return ProcessRunner.run(command, arguments, environment: environment, timeout: 1_800)?.status == 0
    }

    /// npm's cache folder, or the folder `pnpm store path` names.
    static func cacheLive(_ name: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if name == "npm" { return home.appendingPathComponent(".npm/_cacache") }
        guard let pnpm = CommandSearch(home: home).locate("pnpm") else { return nil }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = ([URL(fileURLWithPath: pnpm).deletingLastPathComponent().path] + CommandSearch.systemFolders)
            .joined(separator: ":")
        guard let result = ProcessRunner.run(pnpm, ["store", "path"], environment: environment, timeout: 30), result.status == 0
        else { return nil }
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
    }

    static func commandLinesLive() -> [String] {
        guard let result = ProcessRunner.run("/bin/ps", ["-axww", "-o", "command="], timeout: 10), result.status == 0 else {
            return []
        }
        return result.output.split(whereSeparator: \.isNewline).map(String.init)
    }
}
