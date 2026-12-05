import AppKit
public import Foundation
import Platform

/// An AI command line tool and the folders with its chats and settings, from `data/ai-tools.yaml`.
public struct AIToolData: Equatable, Sendable {
    public let name: String
    /// `manager:name`, as Command Line Tools lists the tool, like `npm:@openai/codex`.
    public let packages: [String]
    /// Folders from the home folder, like `~/.codex`.
    public let data: [String]
    /// Bundle ids of apps that use the same folders.
    public let sharedWith: [String]

    public init(name: String, packages: [String], data: [String], sharedWith: [String]) {
        self.name = name
        self.packages = packages
        self.data = data
        self.sharedWith = sharedWith
    }

    /// What goes with the tool: its folders that exist, or why none do.
    public struct Removal: Equatable, Sendable {
        public let folders: [URL]
        public let keptBecause: String?
    }

    public static let builtIn: [Self] = DataFiles.locate("ai-tools.yaml").flatMap { try? load($0) } ?? []

    public static func load(_ url: URL) throws -> [Self] {
        guard let root = try SafeYAML.load(yaml: String(contentsOf: url, encoding: .utf8)) as? [String: Any], root["version"] as? Int == 1,
            let tools = root["tools"] as? [[String: Any]]
        else { throw LocationsError(description: "ai-tools.yaml needs version 1 and tools") }
        return try tools.map { map in
            guard let name = map["name"] as? String, let packages = map["packages"] as? [String], let data = map["data"] as? [String],
                data.allSatisfy({ $0.hasPrefix("~/") && !$0.split(separator: "/").contains("..") })
            else { throw LocationsError(description: "ai-tools.yaml: each tool needs a name, packages and ~/ data folders") }
            return Self(name: name, packages: packages, data: data, sharedWith: map["shared-with"] as? [String] ?? [])
        }
    }

    public static func liveAppName(_ id: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { $0.deletingPathExtension().lastPathComponent }
    }
}

extension CommandLineTools {
    /// The chats and settings that go with an AI tool when it is uninstalled: none for other tools, none while an app
    /// that shares them is installed, and none when a folder holds something the app protects, like Claude Code's plans.
    public func aiData(of tool: CommandLineTool) -> AIToolData.Removal {
        let package = "\(tool.manager == .homebrew ? "homebrew" : tool.manager.rawValue):\(tool.name)"
        guard let known = aiTools.first(where: { $0.packages.contains(package) }) else { return .init(folders: [], keptBecause: nil) }
        if let app = known.sharedWith.lazy.compactMap(appName).first { return .init(folders: [], keptBecause: "\(app) uses them too") }
        let safety = PathSafety(home: home)
        let folders = known.data.map { home.appendingPathComponent(String($0.dropFirst(2))) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        let protected = folders.contains { folder in
            let relative = String(folder.path.dropFirst(home.path.count + 1))
            let holdsProtected = PathSafety.protectedRelativePaths.contains { inside in
                inside.hasPrefix(relative + "/") && FileManager.default.fileExists(atPath: home.appendingPathComponent(inside).path)
            }
            return safety.check(folder) != .ok || holdsProtected
        }
        if protected { return .init(folders: [], keptBecause: "they hold your plans, skills or other work") }
        return .init(folders: folders, keptBecause: nil)
    }

    /// Moves an uninstalled AI tool's chats and settings to the Trash.
    func removeData(of tool: CommandLineTool) {
        for folder in aiData(of: tool).folders where (try? trash.move(folder)) != nil {
            OperationsLog(home: home).append([.init(area: "Command Line Tools", action: "trashed", bytes: 0, path: folder.path)])
        }
    }
}
