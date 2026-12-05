import Darwin
public import Foundation
public import Platform
public import RuleFormat

public struct Candidate: Equatable, Sendable {
    public let url: URL
    /// The project folder for `directory` rules (where the marker file sits); nil for `paths` rules.
    public let projectRoot: URL?
    /// Where `in-use` and `opened-within` look for activity. The project for `directory` rules; the item itself for
    /// `project-paths` (a worktree is its own unit of work) and `paths` rules.
    public let activityScope: URL

    public init(url: URL, projectRoot: URL?, activityScope: URL? = nil) {
        self.url = url
        self.projectRoot = projectRoot
        self.activityScope = activityScope ?? projectRoot ?? url
    }
}

/// Turns a rule's `find` block into concrete paths. Never walks the whole disk.
public struct Matcher: Sendable {
    public static let maxDepth = 6
    /// Folders never descended into while looking for projects.
    static let neverDescend: Set<String> = ["node_modules", ".git", "Pods", ".build", "target", "DerivedData"]

    public let home: URL
    public let projectRoots: [URL]
    public let safety: PathSafety
    /// Privacy-guarded folders are never listed without Full Disk Access, so macOS never prompts during a scan.
    public let access: DiskAccess
    /// Whether a tool's presence is looked for outside the home folder too. Fixtures look only inside their fake home,
    /// so the tools of the Mac running them never count.
    public let toolsOutsideHome: Bool

    /// `access` nil probes this Mac.
    public init(
        home: URL,
        projectRoots: [URL],
        safety: PathSafety,
        access: DiskAccess? = nil,
        toolsOutsideHome: Bool = true
    ) {
        self.home = home.standardizedFileURL
        self.projectRoots = projectRoots.map(\.standardizedFileURL)
        self.safety = safety
        self.access = access ?? DiskAccess.current(home: home)
        self.toolsOutsideHome = toolsOutsideHome
    }

    public static func defaultProjectRoots(home: URL) -> [URL] {
        ["code", "Developer", "Projects", "src"].map { home.appendingPathComponent($0, isDirectory: true) }
    }

    public func candidates(for find: FindSpec) -> (found: [Candidate], warnings: [String]) {
        candidates(for: find, modifiers: FindModifiers(), now: Date(), installed: { [] })
    }

    /// `installed` is read only for rules that look for leftovers of deleted apps.
    public func candidates(
        for find: FindSpec,
        modifiers: FindModifiers,
        now: Date,
        installed: () -> Set<String>
    ) -> (found: [Candidate], warnings: [String]) {
        var (all, warnings) = unfiltered(find)
        if modifiers.ownerNotInstalled {
            let apps = installed()
            // Without the list of installed apps nothing can be called a leftover.
            if apps.isEmpty {
                warnings.append("could not read the installed apps, so no leftovers were looked for")
                all = []
            } else {
                all = all.filter { InstalledApps.isLeftover(name: $0.url.lastPathComponent, installed: apps) }
            }
        }
        all = filteredByContents(all, modifiers: modifiers, now: now)
        if let tool = modifiers.unlessInstalled, !all.isEmpty {
            let apps = installed()
            if apps.isEmpty {
                warnings.append("could not read the installed apps, so no leftovers were looked for")
                all = []
            } else if ToolCommands(home: home, outsideHome: toolsOutsideHome).isPresent(tool, installedApps: apps) {
                all = []
            }
        }
        if let tool = modifiers.ifInstalled, !all.isEmpty,
            !ToolCommands(home: home, outsideHome: toolsOutsideHome).isPresent(tool, installedApps: installed())
        {
            all = []
        }
        return (Self.apply(modifiers, to: all, now: now), warnings)
    }

    /// `older-than` drops items changed recently; `keep-newest` leaves the newest few out.
    static func apply(_ modifiers: FindModifiers, to candidates: [Candidate], now: Date) -> [Candidate] {
        guard modifiers.olderThan != nil || modifiers.keepNewest != nil else { return candidates }
        let dated = candidates.map { candidate in
            let recorded = modifiers.datedBy.flatMap { RecordedPathCheck.lastDate(in: candidate.url, keys: $0.jsonKeys) }
            return (candidate, recorded ?? modificationDate(candidate.url))
        }
        var kept = dated
        if let keep = modifiers.keepNewest, keep > 0 {
            let newest = Set(dated.sorted { $0.1 > $1.1 }.prefix(keep).map(\.0.url.path))
            kept = kept.filter { !newest.contains($0.0.url.path) }
        }
        if let age = modifiers.olderThan {
            kept = kept.filter { now.timeIntervalSince($0.1) >= age.seconds }
        }
        return kept.map(\.0)
    }

    static func modificationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private func unfiltered(_ find: FindSpec) -> (found: [Candidate], warnings: [String]) {
        var warnings: [String] = []
        let found: [Candidate]
        switch find {
        case .paths(let patterns):
            found =
                patterns
                .flatMap { expand(pattern: $0, warnings: &warnings) }
                .map { Candidate(url: $0, projectRoot: nil) }
        case .projectPaths(let globs):
            var repos: [URL] = []
            for root in projectRoots where FileManager.default.fileExists(atPath: root.path) {
                findRepos(root, depth: 0, into: &repos, warnings: &warnings)
            }
            found = repos.flatMap { repo in
                globs.flatMap { expand(relative: $0, from: repo, warnings: &warnings) }.map {
                    Candidate(url: $0, projectRoot: repo, activityScope: $0)
                }
            }
        case .directory(let name, let markers):
            var results: [Candidate] = []
            for root in projectRoots where FileManager.default.fileExists(atPath: root.path) {
                search(root, depth: 0, target: (name, Set(markers)), into: &results, warnings: &warnings)
            }
            found = results
        case .tagged(let file):
            var results: [Candidate] = []
            for root in projectRoots where FileManager.default.fileExists(atPath: root.path) {
                searchTagged(root, file: file, project: nil, depth: 0, into: &results)
            }
            found = results
        }
        var seen = Set<String>()
        return (
            found.filter { candidate in
                // Places shown for size are named only by size-only rules, which never remove anything.
                let allowed =
                    safety.check(candidate.url) == .ok || safety.checkSystem(candidate.url) == .ok
                    || safety.checkSizeOnly(candidate.url) == .ok
                return allowed && seen.insert(candidate.url.path).inserted
            }
            .sorted { $0.url.path < $1.url.path },
            warnings
        )
    }

    // MARK: Directory search

    /// Finds folders named `target.name` that sit next to one of `target.markers`.
    private func search(
        _ dir: URL,
        depth: Int,
        target: (name: String, markers: Set<String>),
        into results: inout [Candidate],
        warnings: inout [String]
    ) {
        let (name, markers) = target
        guard !access.needsPermission(dir) else { return }
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []
            )
        } catch {
            warnings.append("Could not read \(dir.path)")
            return
        }
        let names = Set(entries.map(\.lastPathComponent))
        if names.contains(name), !markers.isDisjoint(with: names) {
            let target = dir.appendingPathComponent(name, isDirectory: true)
            if isRealDirectory(target) { results.append(Candidate(url: target, projectRoot: dir)) }
        }
        guard depth < Self.maxDepth else { return }
        for entry in entries {
            let child = entry.lastPathComponent
            if child == name || child.hasPrefix(".") || Self.neverDescend.contains(child) { continue }
            if isRealDirectory(entry) {
                search(entry, depth: depth + 1, target: target, into: &results, warnings: &warnings)
            }
        }
    }

    /// The signature every CACHEDIR.TAG starts with, from the Cache Directory Tagging standard.
    static let cacheTagSignature = Data("Signature: 8a477f597d28d172789f06886806bc55".utf8)

    /// Finds folders holding a tag file that starts with the standard signature, and does not look inside one it found.
    /// Hidden folders are searched (tools often hide their caches), except `.git`.
    private func searchTagged(_ dir: URL, file: String, project: URL?, depth: Int, into results: inout [Candidate]) {
        guard !access.needsPermission(dir),
            let entries = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
        else { return }
        let names = Set(entries.map(\.lastPathComponent))
        // The nearest folder with .git or a manifest is the project the cache belongs to, for the in-use guard.
        let project = names.contains(".git") ? dir : project
        if depth > 0, names.contains(file),
            let handle = FileHandle(forReadingAtPath: dir.appendingPathComponent(file).path),
            (try? handle.read(upToCount: Self.cacheTagSignature.count)) == Self.cacheTagSignature
        {
            try? handle.close()
            // Activity is read across the whole project, so a cache is never removed in the middle of a build.
            let owner = project ?? dir.deletingLastPathComponent()
            results.append(Candidate(url: dir, projectRoot: owner, activityScope: owner))
            return
        }
        guard depth < Self.maxDepth else { return }
        for entry in entries where entry.lastPathComponent != ".git" && isRealDirectory(entry) {
            searchTagged(entry, file: file, project: project, depth: depth + 1, into: &results)
        }
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    /// Git projects (folders holding `.git`) below a root, not descending into a project.
    func findRepos(_ dir: URL, depth: Int, into repos: inout [URL], warnings: inout [String]) {
        guard !access.needsPermission(dir) else { return }
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
        else {
            warnings.append("Could not read \(dir.path)")
            return
        }
        if entries.contains(where: { $0.lastPathComponent == ".git" }) {
            repos.append(dir)
            return
        }
        guard depth < Self.maxDepth else { return }
        for entry in entries
        where !entry.lastPathComponent.hasPrefix(".") && !Self.neverDescend.contains(entry.lastPathComponent) && isRealDirectory(entry) {
            findRepos(entry, depth: depth + 1, into: &repos, warnings: &warnings)
        }
    }

    // MARK: Glob expansion

    /// `~/` patterns start at the home folder; `/` patterns, which only admin rules have, at the system root.
    func expand(pattern: String, warnings: inout [String]) -> [URL] {
        let userFolders = "%user-folders/"
        if pattern.hasPrefix(userFolders) {
            guard let root = safety.userFolders else { return [] }
            return expand(relative: String(pattern.dropFirst(userFolders.count)), from: root, warnings: &warnings)
        }
        if pattern.hasPrefix("/") { return expand(relative: String(pattern.dropFirst()), from: safety.systemRoot, warnings: &warnings) }
        return expand(relative: String(pattern.dropFirst(2)), from: home, warnings: &warnings)
    }

    private func expand(relative pattern: String, from base: URL, warnings: inout [String]) -> [URL] {
        let parts = pattern.split(separator: "/").map(String.init)
        var current = [base]
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            var next: [URL] = []
            for base in current {
                if part == "**" {
                    next.append(contentsOf: [base] + descendants(of: base, limit: 8, warnings: &warnings))
                } else if part.contains("*") || part.contains("?") {
                    for entry in children(of: base, warnings: &warnings) where fnmatch(part, entry.lastPathComponent, FNM_PERIOD) == 0 {
                        if isLast || isRealDirectory(entry) { next.append(entry) }
                    }
                } else {
                    let entry = base.appendingPathComponent(part)
                    let allowed = !access.needsPermission(entry) || access.leadsToReadableTrash(entry)
                    if allowed, FileManager.default.fileExists(atPath: entry.path) { next.append(entry) }
                }
            }
            current = next
        }
        return current
    }

    private func children(of dir: URL, warnings: inout [String]) -> [URL] {
        guard !access.needsPermission(dir) else { return [] }
        guard isRealDirectory(dir) else { return [] }
        do {
            return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        } catch {
            warnings.append("Could not read \(dir.path)")
            return []
        }
    }

    private func descendants(of dir: URL, limit: Int, warnings: inout [String]) -> [URL] {
        guard limit > 0 else { return [] }
        var result: [URL] = []
        for child in children(of: dir, warnings: &warnings) where isRealDirectory(child) {
            result.append(child)
            result.append(contentsOf: descendants(of: child, limit: limit - 1, warnings: &warnings))
        }
        return result
    }
}
