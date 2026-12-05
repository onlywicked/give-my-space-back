public import Foundation
import Platform

/// Strict decoding of rule YAML. Unknown keys and conflicting forms are errors, never ignored.
public enum RuleDecoding {
    static let idPattern = #"^[a-z0-9]+(\.[a-z0-9]+(-[a-z0-9]+)*)+$"#
    static let topKeys: Set<String> = [
        "id", "name", "version", "category", "description", "safety", "rebuild", "manage", "find", "keep-if", "enabled", "admin",
        "mark-installed", "empty-in-place",
    ]
    static let findKeys: Set<String> = [
        "paths", "directory", "next-to-any", "project-paths", "tagged", "older-than", "keep-newest", "owner-not-installed",
        "only-uncommitted", "recorded-path-gone", "contained-in-newer", "unless-installed", "if-installed", "codex-chat-gone",
        "codex-project",
        "unless-referenced", "larger-than", "dated-by",
    ]

    public static func decode(yaml: String, file: URL) throws -> Rule {
        func fail(_ message: String) -> RuleError { RuleError(file: file, message: message) }

        let root: Any?
        do {
            root = try SafeYAML.load(yaml: yaml)
        } catch {
            throw fail("not valid YAML: \(error)")
        }
        guard let map = root as? [String: Any] else { throw fail("the rule must be a YAML mapping") }
        try rejectUnknown(map, allowed: topKeys, where: "rule", fail: fail)

        func string(_ key: String, in m: [String: Any] = map) throws -> String {
            guard let value = m[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw fail("\"\(key)\" is required and must be text")
            }
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let id = try string("id")
        guard id.range(of: idPattern, options: .regularExpression) != nil else {
            throw fail("id \"\(id)\" must be lowercase, dot-separated segments of letters, digits and dashes")
        }
        guard let version = map["version"] as? Int, version >= 1 else {
            throw fail("\"version\" is required and must be a whole number of 1 or more")
        }
        let categoryText = try string("category")
        guard let category = RuleCategory(name: categoryText) else {
            throw fail("category \"\(categoryText)\" must be one of: \(RuleCategory.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let safetyText = try string("safety")
        guard let safety = Safety(rawValue: safetyText) else {
            throw fail("safety \"\(safetyText)\" must be safe, check-first or manual")
        }
        var rebuild: String?
        if map["rebuild"] != nil { rebuild = try string("rebuild") }
        var manage: String?
        if map["manage"] != nil { manage = try string("manage") }
        let enabled = try flag(map["enabled"], "enabled", default: true, fail: fail)
        let admin = try flag(map["admin"], "admin", default: false, fail: fail)

        var rule = Rule(
            id: id,
            name: try string("name"),
            version: version,
            category: category,
            description: try string("description"),
            safety: safety,
            rebuild: rebuild,
            find: try decodeFind(map["find"], admin: admin, sizeOnly: safety == .manual, fail: fail),
            modifiers: try decodeModifiers(map["find"], fail: fail),
            keepIf: try decodeGuards(map["keep-if"], fail: fail),
            enabledByDefault: enabled,
            manage: manage,
            admin: admin
        )
        rule.marksInstalled = try flag(map["mark-installed"], "mark-installed", default: false, fail: fail)
        rule.emptiesInPlace = try flag(map["empty-in-place"], "empty-in-place", default: false, fail: fail)
        return rule
    }

    private static func flag(_ value: Any?, _ key: String, default fallback: Bool, fail: (String) -> RuleError) throws -> Bool {
        guard let value else { return fallback }
        guard let on = value as? Bool else { throw fail("\"\(key)\" must be true or false") }
        return on
    }

    /// Admin rules name only allowed system places; every other rule names places in the home folder.
    private static func checkPaths(_ paths: [String], admin: Bool, sizeOnly: Bool, fail: (String) -> RuleError) throws {
        if admin {
            if let bad = paths.first(where: { !SystemPaths.allows(pattern: $0) }) {
                throw fail("path \"\(bad)\" is not a place admin rules may clean")
            }
            return
        }
        let userFolders = "%user-folders/"
        if let bad = paths.first(where: {
            !($0.hasPrefix("~/") && $0.count > 2 || $0.hasPrefix(userFolders) && $0.count > userFolders.count
                || sizeOnly && SystemPaths.allowsSizeOnly(pattern: $0))
        }) {
            throw fail("path \"\(bad)\" must start with ~/ or %user-folders/")
        }
        // A place shown for size is never cleaned, so only a manual rule names it.
        if !sizeOnly, let bad = paths.first(where: { path in SystemPaths.homeSizeOnly.contains { "~/" + $0 == path } }) {
            throw fail("path \"\(bad)\" is shown for size only; its rule must be manual")
        }
        if let bad = paths.first(where: { $0.split(separator: "/").contains("..") }) {
            throw fail("path \"\(bad)\" must not contain ..")
        }
    }

    private static func rejectUnknown(_ map: [String: Any], allowed: Set<String>, where place: String, fail: (String) -> RuleError) throws {
        if let unknown = map.keys.filter({ !allowed.contains($0) }).min() {
            throw fail("unknown key \"\(unknown)\" in \(place)")
        }
    }

    private static func stringList(_ value: Any?, key: String, fail: (String) -> RuleError) throws -> [String] {
        guard let list = value as? [Any], !list.isEmpty else { throw fail("\"\(key)\" must be a non-empty list") }
        return try list.map { item in
            guard let text = item as? String, !text.isEmpty else { throw fail("\"\(key)\" entries must be text") }
            return text
        }
    }

    private static func decodeTagged(_ tag: Any, alone: Bool, fail: (String) -> RuleError) throws -> FindSpec {
        guard alone else { throw fail("find must use one of paths, directory, project-paths or tagged") }
        guard let file = tag as? String, !file.isEmpty, !file.contains("/") else { throw fail("find.tagged must be a file name") }
        return .tagged(file)
    }

    private static func decodeFind(_ value: Any?, admin: Bool, sizeOnly: Bool, fail: (String) -> RuleError) throws -> FindSpec {
        guard let find = value as? [String: Any] else { throw fail("\"find\" is required and must be a mapping") }
        if admin, find["paths"] == nil { throw fail("admin rules find with paths") }
        try rejectUnknown(find, allowed: findKeys, where: "find", fail: fail)
        let hasPaths = find["paths"] != nil
        let hasDirectory = find["directory"] != nil
        if let tag = find["tagged"] {
            return try decodeTagged(tag, alone: !hasPaths && !hasDirectory && find["project-paths"] == nil, fail: fail)
        }
        if find["project-paths"] != nil {
            guard !hasPaths, !hasDirectory else { throw fail("find must use one of paths, directory or project-paths") }
            let globs = try stringList(find["project-paths"], key: "project-paths", fail: fail)
            if let bad = globs.first(where: { $0.hasPrefix("/") || $0.hasPrefix("~") || $0.split(separator: "/").contains("..") }) {
                throw fail("project-paths entry \"\(bad)\" must be relative to the project, without ..")
            }
            return .projectPaths(globs)
        }
        switch (hasPaths, hasDirectory) {
        case (true, true):
            throw fail("find must use either paths or directory, not both")
        case (true, false):
            if find["next-to-any"] != nil { throw fail("find.next-to-any only goes with find.directory") }
            let paths = try stringList(find["paths"], key: "paths", fail: fail)
            try checkPaths(paths, admin: admin, sizeOnly: sizeOnly, fail: fail)
            return .paths(paths)
        case (false, true):
            guard let name = find["directory"] as? String, !name.isEmpty, !name.contains("/"), name != "..", name != "." else {
                throw fail("find.directory must be a single folder name")
            }
            guard find["next-to-any"] != nil else { throw fail("find.directory needs next-to-any marker files") }
            let markers = try stringList(find["next-to-any"], key: "next-to-any", fail: fail)
            if let bad = markers.first(where: { $0.contains("/") }) {
                throw fail("next-to-any entry \"\(bad)\" must be a file name, not a path")
            }
            return .directory(name: name, nextToAny: markers)
        case (false, false):
            throw fail("find needs paths or directory")
        }
    }

    private static func decodeModifiers(_ value: Any?, fail: (String) -> RuleError) throws -> FindModifiers {
        guard let find = value as? [String: Any] else { return FindModifiers() }
        var modifiers = FindModifiers()
        if let raw = find["older-than"] {
            guard let text = raw as? String, let duration = try? RuleDuration(parsing: text) else {
                throw fail("find.older-than needs a duration like 30d")
            }
            modifiers.olderThan = duration
        }
        if let raw = find["keep-newest"] {
            guard let count = raw as? Int, count >= 0 else { throw fail("find.keep-newest must be a whole number") }
            modifiers.keepNewest = count
        }
        func flag(_ key: String) throws -> Bool {
            guard let raw = find[key] else { return false }
            guard let on = raw as? Bool else { throw fail("find.\(key) must be true or false") }
            return on
        }
        modifiers.ownerNotInstalled = try flag("owner-not-installed")
        modifiers.onlyUncommitted = try flag("only-uncommitted")
        modifiers.containedInNewer = try flag("contained-in-newer")
        modifiers.codexChatGone = try flag("codex-chat-gone")
        modifiers.codexProject = try flag("codex-project")
        if let raw = find["recorded-path-gone"] { modifiers.recordedPathGone = try ContentCheckDecoding.recordedPath(raw, fail: fail) }
        if let raw = find["larger-than"] {
            guard let text = raw as? String, let bytes = parseSize(text) else { throw fail("find.larger-than needs a size like 100MB") }
            modifiers.largerThan = bytes
        }
        if let raw = find["dated-by"] { modifiers.datedBy = try ContentCheckDecoding.datedBy(raw, fail: fail) }
        if let raw = find["unless-referenced"] { modifiers.unlessReferenced = try ContentCheckDecoding.references(raw, fail: fail) }
        try decodePresences(find, into: &modifiers, fail: fail)
        return modifiers
    }

    /// `unless-installed` or `if-installed`, never both.
    private static func decodePresences(_ find: [String: Any], into modifiers: inout FindModifiers, fail: (String) -> RuleError) throws {
        if let raw = find["unless-installed"] { modifiers.unlessInstalled = try decodePresence(raw, key: "unless-installed", fail: fail) }
        if let raw = find["if-installed"] { modifiers.ifInstalled = try decodePresence(raw, key: "if-installed", fail: fail) }
        if modifiers.unlessInstalled != nil && modifiers.ifInstalled != nil {
            throw fail("find uses unless-installed or if-installed, not both")
        }
    }

    private static func decodePresence(_ raw: Any, key name: String, fail: (String) -> RuleError) throws -> ToolPresence {
        guard let map = raw as? [String: Any], map.keys.allSatisfy(["apps", "commands", "paths"].contains) else {
            throw fail("find.\(name) takes apps, commands and paths")
        }
        func list(_ key: String) throws -> [String] {
            try map[key].map { try stringList($0, key: "\(name).\(key)", fail: fail) } ?? []
        }
        let apps = try list("apps")
        let commands = try list("commands")
        let paths = try list("paths")
        guard !apps.isEmpty || !commands.isEmpty || !paths.isEmpty else {
            throw fail("find.\(name) needs apps, commands or paths")
        }
        if let bad = commands.first(where: { $0.contains("/") || $0.isEmpty }) {
            throw fail("\(name) command \"\(bad)\" must be a command name")
        }
        if let bad = paths.first(where: { !($0.hasPrefix("~/") || $0.hasPrefix("/")) || $0.split(separator: "/").contains("..") }) {
            throw fail("\(name) path \"\(bad)\" must start with ~/ or /, without ..")
        }
        return ToolPresence(apps: apps, commands: commands, paths: paths)
    }

    private static func decodeGuards(_ value: Any?, fail: (String) -> RuleError) throws -> [GuardSpec] {
        guard let value else { return [] }
        guard let list = value as? [Any] else { throw fail("\"keep-if\" must be a list") }
        return try list.map { item in
            if let name = item as? String {
                switch name {
                case "git-tracked": return .gitTracked
                case "in-use": return .inUse
                case "running-from": return .runningFrom
                case "owner-running": return .ownerRunning
                case "uncommitted-changes": return .uncommittedChanges
                case "unique-commits": return .uniqueCommits
                case "worktree-locked": return .worktreeLocked
                case "submodules": return .submodules
                case "opened-within", "app-running", "linked-from": throw fail("keep-if guard \"\(name)\" needs a value, like \(name): ...")
                default: throw fail("unknown keep-if guard \"\(name)\"")
                }
            }
            guard let map = item as? [String: Any], map.count == 1, let (key, raw) = map.first else {
                throw fail("keep-if entries must be a guard name or a single key: value")
            }
            switch key {
            case "opened-within":
                guard let text = raw as? String, let duration = try? RuleDuration(parsing: text) else {
                    throw fail("opened-within needs a duration like 12h, 7d or 4w")
                }
                return .openedWithin(duration)
            case "app-running":
                guard let bundleID = raw as? String, !bundleID.isEmpty else { throw fail("app-running needs a bundle id") }
                return .appRunning(bundleID: bundleID)
            case "linked-from":
                guard let path = raw as? String, path.hasPrefix("~/"), !path.split(separator: "/").contains("..") else {
                    throw fail("linked-from needs a path inside the home folder, like ~/.local/bin/tool")
                }
                return .linkedFrom(path)
            default:
                throw fail("unknown keep-if guard \"\(key)\"")
            }
        }
    }

    /// "100MB", "2GB", "512KB": a whole number and a unit.
    static func parseSize(_ text: String) -> Int64? {
        let units: [(String, Int64)] = [("GB", 1 << 30), ("MB", 1 << 20), ("KB", 1 << 10)]
        for (unit, scale) in units where text.hasSuffix(unit) {
            guard let value = Int64(text.dropLast(unit.count)), value > 0 else { return nil }
            return value * scale
        }
        return nil
    }
}
