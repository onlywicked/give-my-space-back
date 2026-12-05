import Foundation

/// `recorded-path-gone`: an item names a folder or file it belongs to, in a JSON file inside it or in the item itself,
/// and only items whose recorded path no longer exists are found.
public struct RecordedPath: Equatable, Sendable {
    /// A file inside a found folder, like `workspace.json`. Nil reads the found file itself.
    public let file: String?
    /// Top-level keys tried in order, in the file's JSON object or in each JSON line of it.
    public let jsonKeys: [String]

    public init(file: String?, jsonKeys: [String]) {
        self.file = file
        self.jsonKeys = jsonKeys
    }
}

/// `unless-referenced`: files that name what is still in use, like a tool's settings or a project's pinned version.
/// An item is found only when none of the names they give matches it.
public struct References: Equatable, Sendable {
    public struct Source: Equatable, Sendable {
        /// `~/` paths, with `*` for any one name.
        public let files: [String]
        /// Names of files at the top of each git project under the project roots.
        public let projectFiles: [String]
        /// A regular expression read line by line; its first group is the name.
        public let pattern: String
        /// When this source gives no name, what is in use is unknown, so nothing is found.
        public let required: Bool

        public init(files: [String], projectFiles: [String], pattern: String, required: Bool) {
            self.files = files
            self.projectFiles = projectFiles
            self.pattern = pattern
            self.required = required
        }
    }

    public let sources: [Source]
    /// Patterns where `{ref}` stands for a name, matched like a shell pattern against the item's name, or its whole path.
    public let matches: [String]
    public let againstPath: Bool

    public init(sources: [Source], matches: [String], againstPath: Bool) {
        self.sources = sources
        self.matches = matches
        self.againstPath = againstPath
    }
}

/// `dated-by`: the date a JSON-lines file records last, for `older-than` and `keep-newest`.
public struct DatedBy: Equatable, Sendable {
    /// Keys tried in order in each JSON line, from the last line back; the value is an ISO 8601 date.
    public let jsonKeys: [String]

    public init(jsonKeys: [String]) { self.jsonKeys = jsonKeys }
}

enum ContentCheckDecoding {
    static func datedBy(_ raw: Any, fail: (String) -> RuleError) throws -> DatedBy {
        guard let map = raw as? [String: Any], Set(map.keys) == ["json-keys"] else { throw fail("find.dated-by takes json-keys") }
        return DatedBy(jsonKeys: try texts(map["json-keys"], "dated-by.json-keys", fail: fail))
    }

    static func recordedPath(_ raw: Any, fail: (String) -> RuleError) throws -> RecordedPath {
        guard let map = raw as? [String: Any], Set(map.keys).isSubset(of: ["file", "json-keys"]) else {
            throw fail("find.recorded-path-gone takes file and json-keys")
        }
        let file = try map["file"].map { value -> String in
            guard let text = value as? String, !text.isEmpty, !text.hasPrefix("/"), !text.split(separator: "/").contains("..") else {
                throw fail("recorded-path-gone.file must be a path inside the found folder, like workspace.json")
            }
            return text
        }
        let keys = try texts(map["json-keys"], "recorded-path-gone.json-keys", fail: fail)
        return RecordedPath(file: file, jsonKeys: keys)
    }

    static func references(_ raw: Any, fail: (String) -> RuleError) throws -> References {
        guard let map = raw as? [String: Any], Set(map.keys).isSubset(of: ["sources", "matches", "against"]) else {
            throw fail("find.unless-referenced takes sources, matches and against")
        }
        guard let list = map["sources"] as? [Any], !list.isEmpty else { throw fail("unless-referenced.sources must be a list") }
        let sources = try list.map { try source($0, fail: fail) }
        let matches = try texts(map["matches"], "unless-referenced.matches", fail: fail)
        guard matches.allSatisfy({ $0.contains("{ref}") }) else { throw fail("each unless-referenced.matches entry needs {ref}") }
        let against = map["against"] as? String ?? "name"
        guard ["name", "path"].contains(against) else { throw fail("unless-referenced.against is name or path") }
        return References(sources: sources, matches: matches, againstPath: against == "path")
    }

    private static func source(_ raw: Any, fail: (String) -> RuleError) throws -> References.Source {
        guard let map = raw as? [String: Any], Set(map.keys).isSubset(of: ["files", "project-files", "pattern", "required"]) else {
            throw fail("each unless-referenced source takes files, project-files, pattern and required")
        }
        let files = try map["files"].map { try texts($0, "unless-referenced.files", fail: fail) } ?? []
        let projectFiles = try map["project-files"].map { try texts($0, "unless-referenced.project-files", fail: fail) } ?? []
        guard !files.isEmpty || !projectFiles.isEmpty else { throw fail("an unless-referenced source needs files or project-files") }
        guard files.allSatisfy({ $0.hasPrefix("~/") && !$0.split(separator: "/").contains("..") }) else {
            throw fail("unless-referenced.files must start with ~/, without ..")
        }
        guard projectFiles.allSatisfy({ !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") }) else {
            throw fail("unless-referenced.project-files must be paths inside a project")
        }
        guard let pattern = map["pattern"] as? String,
            let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines), regex.numberOfCaptureGroups >= 1
        else { throw fail("unless-referenced.pattern must be a regular expression with a group for the name") }
        let required = map["required"] as? Bool ?? false
        return References.Source(files: files, projectFiles: projectFiles, pattern: pattern, required: required)
    }

    private static func texts(_ value: Any?, _ key: String, fail: (String) -> RuleError) throws -> [String] {
        guard let list = value as? [Any], !list.isEmpty else { throw fail("\"\(key)\" must be a non-empty list") }
        return try list.map { item in
            guard let text = item as? String, !text.isEmpty else { throw fail("\"\(key)\" entries must be text") }
            return text
        }
    }
}
