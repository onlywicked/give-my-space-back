public import Foundation
import Platform
import RuleFormat

/// What the person asked never to clean. Scans mark these kept and removals skip them, from the app and the CLI.
public struct ProtectedItems: Equatable, Sendable {
    public enum Entry: Equatable, Sendable {
        /// A folder or file and everything in it; `~` is the home folder.
        case path(String)
        /// Any item with this exact name, like `node_modules`.
        case name(String)
        /// Every finding of one rule.
        case rule(String)
    }

    public var entries: [Entry]
    private let home: URL

    public init(entries: [Entry], home: URL) {
        self.entries = entries
        self.home = home.standardizedFileURL
    }

    public static func none(home: URL) -> Self { Self(entries: [], home: home) }

    /// A missing file is an empty list. A file that cannot be read or parsed throws: cleaning without the list the person
    /// wrote would be worse than not cleaning.
    public static func load(from url: URL, home: URL) throws -> Self {
        // Only a list that is truly absent counts as empty. A folder that cannot be opened, or a link to nothing, stops.
        var info = stat()
        if lstat(url.path, &info) != 0 {
            guard errno == ENOENT else {
                throw RuleError(file: url, message: "the Never Clean list cannot be reached, so nothing is cleaned until it can")
            }
            return none(home: home)
        }
        do {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            return Self(entries: try file.entries.map { try $0.entry }, home: home)
        } catch {
            throw RuleError(file: url, message: "the Never Clean list cannot be read, so nothing is cleaned until it is fixed")
        }
    }

    /// Loads the list, applies `change` and saves it, holding a lock so two edits never drop each other's entries.
    public static func modify(at url: URL, home: URL, _ change: (inout Self) -> Void) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let result = try OperationLock(url: url.appendingPathExtension("lock")).run("Never Clean") { () throws in
            var items = try load(from: url, home: home)
            change(&items)
            try items.save(to: url)
        }
        if case .busy(let holder) = result {
            throw RuleError(file: url, message: "the Never Clean list is being changed by \(holder); try again")
        }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(entries: entries.map(Stored.init))).write(to: url, options: .atomic)
    }

    /// A path entry protects itself, everything under it, and every folder that holds it, since removing the folder
    /// would remove it too. Paths compare without regard to case, as on APFS.
    public func protects(path: String, ruleID: String) -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
        return entries.contains { entry in
            switch entry {
            case .rule(let id): return id == ruleID
            case .name(let name): return (target as NSString).lastPathComponent == name.lowercased()
            case .path(let raw):
                let root = expand(raw).lowercased()
                return target == root || target.hasPrefix(root + "/") || root.hasPrefix(target + "/")
            }
        }
    }

    private func expand(_ raw: String) -> String {
        let path = raw == "~" ? home.path : raw.hasPrefix("~/") ? home.appendingPathComponent(String(raw.dropFirst(2))).path : raw
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// On disk each entry is one key: `{"path": "~/code/app"}`, `{"name": "node_modules"}` or `{"rule": "dev.x"}`.
    private struct File: Codable { var entries: [Stored] }

    private struct Stored: Codable {
        var path: String?
        var name: String?
        var rule: String?

        init(_ entry: Entry) {
            switch entry {
            case .path(let value): path = value
            case .name(let value): name = value
            case .rule(let value): rule = value
            }
        }

        var entry: Entry {
            get throws {
                switch (path, name, rule) {
                case (let value?, nil, nil): return .path(value)
                case (nil, let value?, nil): return .name(value)
                case (nil, nil, let value?): return .rule(value)
                default: throw CocoaError(.coderReadCorrupt)
                }
            }
        }
    }
}
