public import Foundation
public import Platform

/// A program installed with Homebrew, pipx or uv that the person asked for.
public struct CommandLineTool: Identifiable, Equatable, Sendable {
    public enum Manager: String, CaseIterable, Sendable {
        case homebrew = "Homebrew"
        case npm
        case pipx
        case uv
    }

    public var id: String { "\(manager.rawValue):\(name)" }
    public let name: String
    public let manager: Manager
    public let version: String?
    /// One line about what it does, when the manager says.
    public let summary: String?
    public let bytes: Int64
    /// Where it is installed, for Show in Finder.
    public let folder: URL?
    /// Installed tools that need it: it cannot be removed while they stay.
    public let neededBy: [String]
    /// A Homebrew service of it is set up; it is stopped before the tool goes.
    public let runsInBackground: Bool

    public init(
        name: String,
        manager: Manager,
        version: String?,
        summary: String?,
        bytes: Int64,
        folder: URL?,
        neededBy: [String] = [],
        runsInBackground: Bool = false
    ) {
        self.name = name
        self.manager = manager
        self.version = version
        self.summary = summary
        self.bytes = bytes
        self.folder = folder
        self.neededBy = neededBy
        self.runsInBackground = runsInBackground
    }
}

/// Lists and uninstalls command line tools with each manager's own commands, as the person, never as root.
public struct CommandLineTools: Sendable {
    public struct Failure: Equatable, Sendable {
        public let name: String
        public let reason: String
    }

    public typealias Runner = @Sendable ([String]) -> (status: Int32, output: String)?

    let home: URL
    let lock: OperationLock
    /// The path of a manager's command, like `brew`, or nil when it is not installed.
    let locate: @Sendable (String) -> String?
    let run: Runner
    let trash: Trash
    /// AI tools and their chats and settings, removed with them.
    let aiTools: [AIToolData]
    /// The name of the installed app with this bundle id.
    let appName: @Sendable (String) -> String?

    public init(
        home: URL,
        lock: OperationLock,
        locate: @escaping @Sendable (String) -> String?,
        run: @escaping Runner,
        trash: Trash = .system,
        aiTools: [AIToolData] = [],
        appName: @escaping @Sendable (String) -> String? = { _ in nil }
    ) {
        self.home = home
        self.lock = lock
        self.locate = locate
        self.run = run
        self.trash = trash
        self.aiTools = aiTools
        self.appName = appName
    }

    /// This Mac's managers, found where they install themselves.
    public static func standard() -> Self {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // The newest Node that nvm installed, after Homebrew's, for npm.
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let nvmBins = ((try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { nvm.path + "/\($0)/bin" }
        let folders = ["/opt/homebrew/bin", "/usr/local/bin", home.path + "/.local/bin", home.path + "/.cargo/bin"] + nvmBins
        var environment = ProcessInfo.processInfo.environment
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        let base = environment
        return Self(
            home: home, lock: OperationLock(home: home),
            locate: { name in folders.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) } },
            run: { command in
                // A tool's own folder first, so npm finds the node installed beside it.
                var env = base
                env["PATH"] =
                    ([URL(fileURLWithPath: command[0]).deletingLastPathComponent().path] + folders + [
                        "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                    ])
                    .joined(separator: ":")
                return ProcessRunner.run(command[0], Array(command.dropFirst()), environment: env, timeout: 900).map {
                    ($0.status, $0.output)
                }
            }, aiTools: AIToolData.builtIn, appName: AIToolData.liveAppName)
    }

    /// Every tool of every manager on this Mac, largest first.
    public func list() -> [CommandLineTool] {
        (homebrewTools() + npmTools() + pipxTools() + uvTools()).sorted { $0.bytes > $1.bytes }
    }

    func homebrewTools() -> [CommandLineTool] {
        guard let brew = locate("brew"),
            let info = run([brew, "info", "--json=v2", "--installed"]), info.status == 0,
            let cellar = run([brew, "--cellar"]), cellar.status == 0
        else { return [] }
        let services = run([brew, "services", "list", "--json"]).map(\.output) ?? "[]"
        let folder = URL(fileURLWithPath: cellar.output.trimmingCharacters(in: .whitespacesAndNewlines), isDirectory: true)
        return Self.homebrew(info: info.output, services: services, cellar: folder)
    }

    func npmTools() -> [CommandLineTool] {
        guard let npm = locate("npm"), let list = run([npm, "ls", "-g", "--depth=0", "--json"]), let root = run([npm, "root", "-g"]),
            root.status == 0
        else { return [] }
        return Self.npm(list: list.output, root: URL(fileURLWithPath: root.output.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    func pipxTools() -> [CommandLineTool] {
        guard let pipx = locate("pipx"), let list = run([pipx, "list", "--json"]), list.status == 0 else { return [] }
        let venvs = run([pipx, "environment", "--value", "PIPX_LOCAL_VENVS"]).map {
            $0.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Self.pipx(list: list.output, venvs: URL(fileURLWithPath: venvs ?? home.path + "/.local/pipx/venvs", isDirectory: true))
    }

    func uvTools() -> [CommandLineTool] {
        guard let uv = locate("uv"), let list = run([uv, "tool", "list"]), list.status == 0 else { return [] }
        let dir = run([uv, "tool", "dir"]).map { $0.output.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Self.uv(list: list.output, tools: URL(fileURLWithPath: dir ?? home.path + "/.local/share/uv/tools", isDirectory: true))
    }

    // MARK: Reading each manager's output

    /// Formulae installed on request, with the installed formulae that need each one. Dependencies nobody asked for are
    /// left out: removing what needed them takes them along.
    static func homebrew(info: String, services: String, cellar: URL) -> [CommandLineTool] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(info.utf8)) as? [String: Any],
            let formulae = root["formulae"] as? [[String: Any]]
        else { return [] }
        let running = Set(
            ((try? JSONSerialization.jsonObject(with: Data(services.utf8))) as? [[String: Any]] ?? [])
                .filter { ($0["status"] as? String).map { $0 != "none" && $0 != "stopped" } ?? false }
                .compactMap { $0["name"] as? String })
        var neededBy: [String: [String]] = [:]
        for formula in formulae {
            guard let name = formula["name"] as? String, let installed = (formula["installed"] as? [[String: Any]])?.first else { continue }
            for dependency in installed["runtime_dependencies"] as? [[String: Any]] ?? [] {
                if let needed = dependency["full_name"] as? String { neededBy[needed, default: []].append(name) }
            }
        }
        return formulae.compactMap { formula in
            guard let name = formula["name"] as? String, let fullName = formula["full_name"] as? String,
                let installed = (formula["installed"] as? [[String: Any]])?.first,
                installed["installed_on_request"] as? Bool == true
            else { return nil }
            let folder = cellar.appendingPathComponent(name, isDirectory: true)
            return CommandLineTool(
                name: name, manager: .homebrew, version: installed["version"] as? String, summary: formula["desc"] as? String,
                bytes: Sizer.allocatedBytes(of: folder), folder: folder, neededBy: (neededBy[fullName] ?? []).sorted(),
                runsInBackground: running.contains(name))
        }
    }

    /// The Homebrew cask whose `app` artifact is this app bundle name, like `orbstack` for `OrbStack.app`.
    static func cask(owning appName: String, info: String) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(info.utf8)) as? [String: Any],
            let casks = root["casks"] as? [[String: Any]]
        else { return nil }
        return casks.first { cask in
            (cask["artifacts"] as? [Any] ?? []).contains { artifact in
                ((artifact as? [String: Any])?["app"] as? [Any])?.contains { ($0 as? String) == appName } == true
            }
        }?["token"] as? String
    }

    /// After an app installed with Homebrew went to the Trash, clears Homebrew's record of it, so Homebrew stops listing
    /// and updating an app that is gone. Only for an app that was directly in /Applications or ~/Applications, where
    /// Homebrew puts apps, and only once it is no longer there, so Homebrew never deletes it.
    public func forgetCask(ofApp bundle: URL) {
        let folder = bundle.deletingLastPathComponent().standardizedFileURL.path
        let applications = ["/Applications", home.appendingPathComponent("Applications").standardizedFileURL.path]
        guard applications.contains(folder), !FileManager.default.fileExists(atPath: bundle.path), let brew = locate("brew"),
            let info = run([brew, "info", "--json=v2", "--installed"]), info.status == 0,
            let token = Self.cask(owning: bundle.lastPathComponent, info: info.output)
        else { return }
        _ = run([brew, "uninstall", "--cask", "--force", token])
    }

    /// Global npm packages, without npm and corepack, which come with Node.
    static func npm(list: String, root: URL) -> [CommandLineTool] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [String: Any],
            let packages = object["dependencies"] as? [String: Any]
        else { return [] }
        return packages.keys.filter { $0 != "npm" && $0 != "corepack" }.sorted().map { name in
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let version = (packages[name] as? [String: Any])?["version"] as? String
            return CommandLineTool(
                name: name, manager: .npm, version: version, summary: nil, bytes: Sizer.allocatedBytes(of: folder), folder: folder)
        }
    }

    static func pipx(list: String, venvs: URL) -> [CommandLineTool] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [String: Any],
            let packages = root["venvs"] as? [String: Any]
        else { return [] }
        return packages.keys.sorted().map { name in
            let metadata = (packages[name] as? [String: Any])?["metadata"] as? [String: Any]
            let version = (metadata?["main_package"] as? [String: Any])?["package_version"] as? String
            let folder = venvs.appendingPathComponent(name, isDirectory: true)
            return CommandLineTool(
                name: name, manager: .pipx, version: version, summary: nil, bytes: Sizer.allocatedBytes(of: folder), folder: folder)
        }
    }

    /// `uv tool list` prints each tool as `name v1.2.3`, followed by its commands on lines starting with `- `.
    static func uv(list: String, tools: URL) -> [CommandLineTool] {
        list.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ")
            guard !line.hasPrefix("-"), parts.count >= 2, parts[1].hasPrefix("v") else { return nil }
            let name = String(parts[0])
            let folder = tools.appendingPathComponent(name, isDirectory: true)
            return CommandLineTool(
                name: name, manager: .uv, version: String(parts[1].dropFirst()), summary: nil, bytes: Sizer.allocatedBytes(of: folder),
                folder: folder)
        }
    }

    // MARK: Uninstalling

    /// Uninstalls each tool with its manager's own command. Homebrew tools are checked again first: one still needed by a
    /// formula that stays is refused. A tool that is needed only by others going too goes after them. Services stop
    /// first, and Homebrew then removes the libraries nothing needs any more.
    public func uninstall(_ chosen: [CommandLineTool]) -> [Failure] {
        switch lock.run("Apps", { uninstallHoldingLock(chosen) }) {
        case .done(let failures): return failures
        case .busy(let holder): return chosen.map { Failure(name: $0.name, reason: "another cleanup is running (\(holder))") }
        }
    }

    private func uninstallHoldingLock(_ chosen: [CommandLineTool]) -> [Failure] {
        var failures: [Failure] = []
        let brewChosen = chosen.filter { $0.manager == .homebrew }
        if !brewChosen.isEmpty, let brew = locate("brew") {
            let current = Dictionary(homebrewTools().map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            let going = Set(brewChosen.map(\.name))
            var removed = 0
            // Tools nothing chosen needs go first, so a dependency is free by the time its turn comes.
            for tool in brewChosen.sorted(by: { (current[$0.name]?.neededBy.count ?? 0) < (current[$1.name]?.neededBy.count ?? 0) }) {
                let staying = (current[tool.name]?.neededBy ?? []).filter { !going.contains($0) }
                if let first = staying.first {
                    failures.append(Failure(name: tool.name, reason: "\(first) needs it"))
                    continue
                }
                if current[tool.name]?.runsInBackground == true { _ = run([brew, "services", "stop", tool.name]) }
                if run([brew, "uninstall", tool.name])?.status == 0 {
                    removed += 1
                    record(tool)
                } else {
                    failures.append(Failure(name: tool.name, reason: "Homebrew could not uninstall it"))
                }
            }
            if removed > 0 { _ = run([brew, "autoremove"]) }
        }
        for tool in chosen where tool.manager != .homebrew {
            let command: [String]? =
                switch tool.manager {
                case .npm: locate("npm").map { [$0, "uninstall", "-g", tool.name] }
                case .pipx: locate("pipx").map { [$0, "uninstall", tool.name] }
                case .uv: locate("uv").map { [$0, "tool", "uninstall", tool.name] }
                case .homebrew: nil  // uninstalled above
                }
            guard let command, run(command)?.status == 0 else {
                failures.append(Failure(name: tool.name, reason: "\(tool.manager.rawValue) could not uninstall it"))
                continue
            }
            record(tool)
        }
        return failures
    }

    private func record(_ tool: CommandLineTool) {
        removeData(of: tool)
        OperationsLog(home: home).append([
            .init(area: "Command Line Tools", action: "uninstalled", bytes: tool.bytes, path: tool.folder?.path ?? tool.name)
        ])
    }
}
