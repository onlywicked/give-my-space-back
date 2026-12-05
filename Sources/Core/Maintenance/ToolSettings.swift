import CryptoKit
import Foundation
import Platform

/// One entry in an AI tool's settings that points at a program no longer on this Mac: an MCP server or a hook that fails
/// every time the tool starts.
struct SettingsOrphan: Equatable {
    enum Edit: Equatable {
        case json([JSONText.Step])
        /// A Codex `[mcp_servers.<name>]` table and its subtables.
        case tomlTable(String)
    }

    let tool: String
    let file: URL
    let edit: Edit
    let label: String
}

/// MCP servers and hooks of removed programs, in the settings of 10 AI tools. Entries are removed from the file's text one
/// by one, so the rest stays exactly as written; a copy of each file goes to the Trash first.
enum ToolSettings {
    enum Layout {
        /// `<key>.<name>.command` (and `args`), like `mcpServers` in most tools or `servers` in VS Code.
        case servers(key: String)
        /// OpenCode: `mcp.<name>.command` is an array, the program first.
        case openCode
        /// Claude Code and Codex hooks: `hooks.<event>[i].hooks[j].command`, a shell line.
        case hooks
        /// `~/.claude.json`: servers at the top and per project, and projects whose folder is gone.
        case claudeState
        case codexTOML
    }

    struct Source {
        let tool: String
        let path: String
        let layouts: [Layout]
        /// Programs that rewrite this file while they run; it is left alone until they are closed.
        var owners: Set<String> = []
    }

    static let sources = [
        Source(tool: "Claude Code", path: ".claude/settings.json", layouts: [.hooks, .servers(key: "mcpServers")]),
        Source(tool: "Claude Code", path: ".claude.json", layouts: [.claudeState], owners: ["claude"]),
        Source(tool: "Codex", path: ".codex/config.toml", layouts: [.codexTOML]),
        Source(tool: "Codex", path: ".codex/hooks.json", layouts: [.hooks]),
        Source(
            tool: "Claude", path: "Library/Application Support/Claude/claude_desktop_config.json", layouts: [.servers(key: "mcpServers")]),
        Source(tool: "Cursor", path: ".cursor/mcp.json", layouts: [.servers(key: "mcpServers")]),
        Source(tool: "Windsurf", path: ".codeium/windsurf/mcp_config.json", layouts: [.servers(key: "mcpServers")]),
        Source(tool: "Gemini", path: ".gemini/settings.json", layouts: [.servers(key: "mcpServers")]),
        Source(tool: "VS Code", path: "Library/Application Support/Code/User/mcp.json", layouts: [.servers(key: "servers")]),
        Source(tool: "Copilot", path: ".copilot/mcp-config.json", layouts: [.servers(key: "mcpServers")]),
        Source(tool: "OpenCode", path: ".config/opencode/opencode.json", layouts: [.openCode]),
    ]

    static func orphans(home: URL) -> [SettingsOrphan] {
        sources.flatMap { orphans(in: $0, home: home) }
    }

    static func orphans(in source: Source, home: URL) -> [SettingsOrphan] {
        let file = home.appendingPathComponent(source.path)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let programs = Programs(home: home)
        if source.layouts.contains(where: { if case .codexTOML = $0 { true } else { false } }) {
            return CodexTOML.servers(in: text).compactMap { server in
                guard programs.isGone(server.command, server.args) else { return nil }
                return SettingsOrphan(
                    tool: source.tool, file: file, edit: .tomlTable(server.name), label: "\(source.tool) MCP server \(server.name)")
            }
        }
        guard let root = JSONText.parse(text) as? [String: Any] else { return [] }
        return source.layouts.flatMap { layout -> [(path: [JSONText.Step], label: String)] in
            switch layout {
            case .servers(let key): servers(root[key], at: [.key(key)], programs)
            case .openCode: openCode(root["mcp"], programs)
            case .hooks: hooks(root["hooks"], programs)
            case .claudeState: claudeState(root, programs)
            case .codexTOML: []
            }
        }
        .map { SettingsOrphan(tool: source.tool, file: file, edit: .json($0.path), label: "\(source.tool) \($0.label)") }
    }

    private static func servers(_ value: Any?, at path: [JSONText.Step], _ programs: Programs) -> [(path: [JSONText.Step], label: String)] {
        guard let servers = value as? [String: Any] else { return [] }
        return servers.keys.sorted().compactMap { name in
            guard let server = servers[name] as? [String: Any], let command = server["command"] as? String,
                programs.isGone(command, server["args"] as? [String] ?? [])
            else { return nil }
            return (path + [.key(name)], "MCP server \(name)")
        }
    }

    private static func openCode(_ value: Any?, _ programs: Programs) -> [(path: [JSONText.Step], label: String)] {
        guard let servers = value as? [String: Any] else { return [] }
        return servers.keys.sorted().compactMap { name in
            guard let line = (servers[name] as? [String: Any])?["command"] as? [String], let command = line.first,
                programs.isGone(command, Array(line.dropFirst()))
            else { return nil }
            return ([.key("mcp"), .key(name)], "MCP server \(name)")
        }
    }

    /// A group whose hooks are all gone goes whole; otherwise only the gone hooks.
    private static func hooks(_ value: Any?, _ programs: Programs) -> [(path: [JSONText.Step], label: String)] {
        guard let events = value as? [String: Any] else { return [] }
        return events.keys.sorted().flatMap { event -> [(path: [JSONText.Step], label: String)] in
            let groups = events[event] as? [[String: Any]] ?? []
            return groups.enumerated().flatMap { index, group -> [(path: [JSONText.Step], label: String)] in
                let hooks = group["hooks"] as? [[String: Any]] ?? []
                let gone = hooks.enumerated().compactMap { item -> (Int, String)? in
                    guard let line = item.element["command"] as? String, let missing = programs.goneProgram(inShellLine: line) else {
                        return nil
                    }
                    return (item.offset, missing)
                }
                let base: [JSONText.Step] = [.key("hooks"), .key(event), .index(index)]
                if !gone.isEmpty, gone.count == hooks.count { return gone.prefix(1).map { (base, "hook: \($0.1)") } }
                return gone.map { (base + [.key("hooks"), .index($0.0)], "hook: \($0.1)") }
            }
        }
    }

    private static func claudeState(_ root: [String: Any], _ programs: Programs) -> [(path: [JSONText.Step], label: String)] {
        var found = servers(root["mcpServers"], at: [.key("mcpServers")], programs)
        let projects = root["projects"] as? [String: Any] ?? [:]
        for folder in projects.keys.sorted() {
            if !FileManager.default.fileExists(atPath: folder) {
                found.append(([.key("projects"), .key(folder)], "settings for \(folder)"))
            } else {
                found += servers(
                    (projects[folder] as? [String: Any])?["mcpServers"], at: [.key("projects"), .key(folder), .key("mcpServers")], programs)
            }
        }
        return found
    }

    /// Counts only entries that can go now: a file whose program is running waits, and says so when nothing else is found.
    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        let running = env.runningCommands()
        var waiting: [String] = []
        var count = 0
        for source in sources {
            let found = orphans(in: source, home: env.home).count
            guard found > 0 else { continue }
            if running.isDisjoint(with: source.owners) { count += found } else { waiting.append(source.tool) }
        }
        if count == 0, let tool = waiting.first { return .skip("Quit \(tool) first") }
        return MaintenanceChecks.found(count)
    }

    /// For each file: read it, skip it while a program that rewrites it runs, copy it to the Trash, apply each removal
    /// checking that the result means exactly the file minus that entry, and write it only if nobody changed it meanwhile.
    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        var removed = 0
        var problems: [String] = []
        for source in sources {
            let found = orphans(in: source, home: env.home)
            guard let file = found.first?.file else { continue }
            if !env.runningCommands().isDisjoint(with: source.owners) {
                problems.append("Quit \(source.tool) first")
                continue
            }
            switch rewrite(file, removing: found, env) {
            case .success(let count): removed += count
            case .failure(let problem): problems.append(problem.message)
            }
        }
        let summary = removed == 1 ? "Removed 1 entry" : "Removed \(removed) entries"
        if problems.isEmpty { return MaintenanceResult(taskID: taskID, succeeded: true, message: summary) }
        let message = (removed > 0 ? [summary] : []) + Array(Set(problems)).sorted()
        return MaintenanceResult(taskID: taskID, succeeded: false, message: message.joined(separator: "; "))
    }

    struct Problem: Error { let message: String }

    private static func rewrite(_ file: URL, removing found: [SettingsOrphan], _ env: MaintenanceEnvironment) -> Result<Int, Problem> {
        let target = file.resolvingSymlinksInPath()
        guard let original = try? String(contentsOf: target, encoding: .utf8) else {
            return .failure(Problem(message: "Could not read \(file.lastPathComponent)"))
        }
        var text = original
        // Later array elements first, so earlier indexes still point at the same element.
        for orphan in found.sorted(by: { order($0.edit) > order($1.edit) }) {
            switch orphan.edit {
            case .json(let path):
                guard let next = JSONText.removing(path, from: text), JSONText.isExactly(original: text, minus: path, edited: next) else {
                    return .failure(Problem(message: "Could not change \(file.lastPathComponent) safely"))
                }
                text = next
            case .tomlTable(let name):
                guard let next = CodexTOML.removingServer(name, from: text) else {
                    return .failure(Problem(message: "Could not change \(file.lastPathComponent) safely"))
                }
                text = next
            }
        }
        do {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            let backup = copy.appendingPathComponent("\(file.lastPathComponent) before cleanup")
            try original.write(to: backup, atomically: true, encoding: .utf8)
            _ = try env.trash.move(backup)
            try? FileManager.default.removeItem(at: copy)
            // Written only if the file is still what was read.
            guard (try? String(contentsOf: target, encoding: .utf8)).map(digest) == digest(original) else {
                return .failure(Problem(message: "\(file.lastPathComponent) changed since the check"))
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: target.path)
            try text.write(to: target, atomically: true, encoding: .utf8)
            if let permissions = attributes?[.posixPermissions] {
                try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
            }
        } catch {
            return .failure(Problem(message: "Could not save \(file.lastPathComponent)"))
        }
        return .success(found.count)
    }

    private static func digest(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).description }

    /// Sorts edits so that, within one array, a higher index comes first.
    private static func order(_ edit: SettingsOrphan.Edit) -> String {
        guard case .json(let path) = edit else { return "" }
        return path.map { step in
            switch step {
            case .key(let key): "k" + key
            case .index(let index): String(format: "i%08d", index)
            }
        }
        .joined(separator: "\u{1}")
    }
}

/// Decides whether a command names a program that is no longer on this Mac. Only absolute paths count: a bare name like
/// `npx` is found on PATH at run time and is never called gone.
struct Programs {
    let home: URL
    static let launchers: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "bash", "sh", "zsh", "uv", "perl"]

    func expand(_ path: String) -> String {
        for prefix in ["~/", "$HOME/", "${HOME}/"] where path.hasPrefix(prefix) {
            return home.appendingPathComponent(String(path.dropFirst(prefix.count))).path
        }
        return path
    }

    /// The missing program or script, if any.
    func missing(_ command: String, _ args: [String]) -> String? {
        let program = expand(command)
        if program.contains("$") { return nil }
        if program.hasPrefix("/") { return FileManager.default.fileExists(atPath: program) ? nil : program }
        guard Self.launchers.contains(URL(fileURLWithPath: program).lastPathComponent),
            let script = args.first(where: { !$0.hasPrefix("-") }).map(expand), !args.contains("-c"), script.hasPrefix("/"),
            !script.contains("$")
        else { return nil }
        return FileManager.default.fileExists(atPath: script) ? nil : script
    }

    func isGone(_ command: String, _ args: [String]) -> Bool { missing(command, args) != nil }

    func goneProgram(inShellLine line: String) -> String? {
        let words = Self.words(line)
        guard let first = words.first else { return nil }
        if ["/bin/sh", "/bin/bash", "/bin/zsh", "sh", "bash", "zsh"].contains(first), words.dropFirst().first == "-c" { return nil }
        return missing(first, Array(words.dropFirst()))
    }

    /// Splits a shell line into words, honouring single and double quotes; stops at the first operator.
    static func words(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var hasWord = false
        for char in line {
            if let open = quote {
                if char == open { quote = nil } else { current.append(char) }
            } else if char == "'" || char == "\"" {
                quote = char
                hasWord = true
            } else if char == " " || char == "\t" {
                if hasWord || !current.isEmpty { words.append(current) }
                current = ""
                hasWord = false
            } else if "|;&<>".contains(char) {
                break
            } else {
                current.append(char)
            }
        }
        if hasWord || !current.isEmpty { words.append(current) }
        return words
    }
}

/// Codex's `config.toml`, read and changed only at the level of `[mcp_servers.<name>]` tables.
enum CodexTOML {
    struct Server: Equatable {
        let name: String
        let command: String
        let args: [String]
    }

    private static func header(_ line: Substring) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), !trimmed.hasPrefix("[["), trimmed.hasSuffix("]") else { return nil }
        return String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    }

    private static func name(ofServerTable table: String) -> String? {
        guard table.hasPrefix("mcp_servers.") else { return nil }
        let rest = table.dropFirst("mcp_servers.".count)
        if rest.hasPrefix("\""), let end = rest.dropFirst().firstIndex(of: "\"") {
            return rest.index(after: end) == rest.endIndex ? String(rest.dropFirst()[..<end]) : nil
        }
        return rest.contains(".") ? nil : String(rest)
    }

    static func servers(in text: String) -> [Server] {
        var found: [Server] = []
        var current: String?
        var command: String?
        var args: [String] = []
        func finish() {
            if let current, let command { found.append(Server(name: current, command: command, args: args)) }
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let table = header(line) {
                if let named = name(ofServerTable: table) {
                    finish()
                    (current, command, args) = (named, nil, [])
                } else if let current, table.hasPrefix("mcp_servers.\(current).") || table.hasPrefix("mcp_servers.\"\(current)\".") {
                    continue
                } else {
                    finish()
                    (current, command, args) = (nil, nil, [])
                }
                continue
            }
            guard current != nil, let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if key == "command" { command = JSONText.parse(value) as? String }
            if key == "args" { args = JSONText.parse(value) as? [String] ?? [] }
        }
        finish()
        return found
    }

    /// The text without the server's table and its subtables, up to the next other table. Nil when it is not there.
    static func removingServer(_ name: String, from text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let start = lines.firstIndex(where: { header($0).flatMap(name(ofServerTable:)) == name }) else { return nil }
        var end = start + 1
        while end < lines.count {
            if let table = header(lines[end]), !(table.hasPrefix("mcp_servers.\(name).") || table.hasPrefix("mcp_servers.\"\(name)\".")) {
                break
            }
            end += 1
        }
        var kept = Array(lines[..<start]) + Array(lines[end...])
        if end == lines.count { while kept.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { kept.removeLast() } }
        let result = kept.joined(separator: "\n")
        return servers(in: result).contains { $0.name == name } ? nil : result
    }
}
