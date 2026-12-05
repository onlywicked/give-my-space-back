public import CleanEngine
public import Foundation
public import RuleFormat

/// Turns a scan's findings into one row per rule for Results.
public enum Groups {
    public static func make(findings: [Finding], rules: [LoadedRule], home: URL? = nil) -> [FindingGroup] {
        let byRule = Dictionary(grouping: findings.filter { $0.keptReason == nil }, by: \.ruleID)
        return rules.compactMap { loaded -> FindingGroup? in
            guard let items = byRule[loaded.rule.id], !items.isEmpty else { return nil }
            let location = location(of: items.map(\.path), home: home)
            var group = FindingGroup(
                id: loaded.rule.id,
                title: loaded.rule.name,
                detail: detail(for: loaded.rule, items: items, location: location),
                description: loaded.rule.description,
                rebuild: loaded.rule.rebuild,
                safety: loaded.rule.safety,
                category: loaded.rule.category,
                findings: items.sorted { $0.bytes > $1.bytes }
            )
            group.location = location
            group.needsPassword = loaded.rule.admin
            group.marksInstalled = loaded.rule.marksInstalled
            group.appIDs = appIDs(of: loaded.rule)
            group.checks =
                loaded.rule.keepIf.map(check) + ["Same folder as at the scan", "Not on your Never Clean list"]
                + (loaded.rule.admin ? ["Removed only after you give your password"] : [])
            return group
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// The apps a rule names: the ones whose running keeps its items, the ones it needs installed, then the AI tool's own
    /// app, each once.
    static func appIDs(of rule: Rule) -> [String] {
        var ids: [String] = rule.keepIf.compactMap { if case .appRunning(let id) = $0 { id } else { nil } }
        ids += rule.modifiers.ifInstalled?.apps ?? []
        if rule.category == .aiTools { ids += AITool.appIDs(AITool.name(forRuleID: rule.id)) }
        var seen = Set<String>()
        return ids.filter { seen.insert($0.lowercased()).inserted }
    }

    /// The one path, or the deepest folder every path is inside.
    static func location(of paths: [String], home: URL?) -> String {
        guard var common = paths.first.map({ $0.split(separator: "/").map(String.init) }) else { return "" }
        for path in paths.dropFirst() {
            let parts = path.split(separator: "/").map(String.init)
            common = Array(zip(common, parts).prefix { $0 == $1 }.map(\.0))
        }
        let path = "/" + common.joined(separator: "/")
        guard let home else { return path }
        // The home folder can be spelled two ways when it sits behind a symlink, like /var and /private/var.
        let resolved = realpath(home.path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        }
        for homePath in Set([home.standardizedFileURL.path, resolved].compactMap(\.self)) {
            if path == homePath { return "~" }
            if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        }
        return path
    }

    static func check(_ guardSpec: GuardSpec) -> String {
        switch guardSpec {
        case .gitTracked: "No files git tracks"
        case .inUse: "No program is working in the project"
        case .runningFrom: "No program runs from it"
        case .ownerRunning: "The app it belongs to is not running"
        case .openedWithin(let duration): "Nothing in the project changed in the last \(duration.spoken)"
        case .appRunning: "Its app is not running"
        case .uncommittedChanges: "No uncommitted work"
        case .uniqueCommits: "No commits that are only here"
        case .worktreeLocked: "Not locked by git"
        case .submodules: "No submodules set up"
        case .linkedFrom: "No command points into it"
        }
    }

    /// The line under the group's name: how many projects it spans, or where its items are.
    static func detail(for rule: Rule, items: [Finding], location: String) -> String {
        switch rule.find {
        case .projectPaths:
            let projects = Set(
                items.map {
                    URL(fileURLWithPath: $0.path).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
                }
            ).count
            return "\(items.count) \(items.count == 1 ? "item" : "items") in \(projects) \(projects == 1 ? "project" : "projects")"
        case .directory:
            return "\(items.count) \(items.count == 1 ? "project" : "projects")"
        case .tagged:
            return "\(items.count) \(items.count == 1 ? "folder" : "folders") in your projects"
        case .paths:
            return items.count == 1 ? location : "\(items.count) items in \(location)"
        }
    }
}
