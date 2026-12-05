import CleanEngine
public import Foundation
import Platform
public import RuleFormat

/// A rule test: a fake home folder, optional git and process state, and the expected result.
public struct Fixture: Sendable {
    /// The fake `/` inside the fake home.
    static let systemRoot = ".fixture-root"

    public struct FileEntry: Sendable {
        public let path: String
        public let size: Int64?
        public let modifiedAgo: RuleDuration?
        /// What the file says, for files a rule reads, like a CACHEDIR.TAG.
        public var text: String?
        /// SQL that makes the file a SQLite database, for rules that read a tool's database. `{home}` is the fixture home.
        public var sql: String?
    }

    public struct Symlink: Sendable {
        public let path: String
        public let target: String
    }

    public struct Worktree: Sendable {
        public let path: String
        public let dirty: Bool
        /// How long ago the worktree's files last changed; git checks them out with the current time.
        public let modifiedAgo: RuleDuration?
    }

    public struct Repo: Sendable {
        public let path: String
        public let track: [String]
        public let worktrees: [Worktree]
    }

    public struct Kept: Equatable, Sendable {
        public let path: String
        public let reason: String
    }

    public let description: String
    public let roots: [String]
    public let files: [FileEntry]
    public let gitRepos: [Repo]
    public let symlinks: [Symlink]
    public let cwds: [String]
    /// Files running programs run from, inside the fake home.
    public let programs: [String]
    public let apps: [String]
    /// Bundle ids of the apps installed on the fake Mac.
    public let installed: [String]
    public let found: [String]
    public let kept: [Kept]

    public static func decode(yaml: String, file: URL) throws -> Self {
        let decoder = FixtureDecoder(file: file)
        guard let map = try SafeYAML.load(yaml: yaml) as? [String: Any] else { throw decoder.fail("fixture must be a YAML mapping") }
        let allowed: Set<String> = ["description", "roots", "files", "symlinks", "git", "processes", "installed", "expect"]
        if let unknown = map.keys.filter({ !allowed.contains($0) }).min() { throw decoder.fail("unknown key \"\(unknown)\" in fixture") }
        let processes = map["processes"] as? [String: Any] ?? [:]
        guard let expect = map["expect"] as? [String: Any] else { throw decoder.fail("fixture needs expect") }

        return Self(
            description: map["description"] as? String ?? file.lastPathComponent,
            roots: try decoder.insideAll(decoder.strings(map["roots"], "roots"), "roots"),
            files: try decoder.files(map["files"]),
            gitRepos: try decoder.repos(map["git"]),
            symlinks: try decoder.symlinks(map["symlinks"]),
            cwds: try decoder.insideAll(decoder.strings(processes["cwds"], "cwds"), "processes.cwds"),
            programs: try decoder.insideAll(decoder.strings(processes["programs"], "programs"), "processes.programs"),
            apps: try decoder.strings(processes["apps"], "apps"),
            installed: try decoder.strings(map["installed"], "installed"),
            found: try decoder.strings(expect["found"], "found"),
            kept: try decoder.kept(expect["kept"])
        )
    }

    static func parseSize(_ text: String) -> Int64? {
        let units: [(String, Int64)] = [("GB", 1 << 30), ("MB", 1 << 20), ("KB", 1 << 10), ("B", 1)]
        for (suffix, factor) in units where text.hasSuffix(suffix) {
            return Int64(text.dropLast(suffix.count)).map { $0 * factor }
        }
        return Int64(text)
    }
}

/// Strict decoding of the parts of a fixture file.
private struct FixtureDecoder {
    let file: URL

    func fail(_ message: String) -> RuleError { RuleError(file: file, message: message) }

    func strings(_ value: Any?, _ key: String) throws -> [String] {
        guard let value else { return [] }
        guard let list = value as? [Any], let texts = list as? [String] else { throw fail("\"\(key)\" must be a list of text") }
        return texts
    }

    /// Fixture paths are relative to the fake home and may never leave it. A path starting with `/` is a system place
    /// for admin rules: it lives in the fake system root inside the fake home.
    func inside(_ path: String, _ key: String) throws -> String {
        if path.hasPrefix("/"), path.count > 1 { return try inside(Fixture.systemRoot + path, key) }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~"), !parts.contains(".."), !parts.contains("") else {
            throw fail("\(key) path \"\(path)\" must be relative to the fixture home, without .. or a leading / or ~")
        }
        return path
    }

    func insideAll(_ paths: [String], _ key: String) throws -> [String] { try paths.map { try inside($0, key) } }

    func list(_ value: Any?, _ key: String) throws -> [Any] {
        guard let list = (value ?? []) as? [Any] else { throw fail("\"\(key)\" must be a list") }
        return list
    }

    func files(_ value: Any?) throws -> [Fixture.FileEntry] {
        try list(value, "files").map { item in
            if let path = item as? String { return Fixture.FileEntry(path: try inside(path, "files"), size: nil, modifiedAgo: nil) }
            guard let entry = item as? [String: Any], let path = entry["path"] as? String else {
                throw fail("each file is a path or {path, size, modified, text, sql}")
            }
            var size: Int64?
            if let text = entry["size"].map({ "\($0)" }) {
                guard let parsed = Fixture.parseSize(text) else { throw fail("size \"\(text)\" must look like 512, 10KB, 1MB or 2GB") }
                size = parsed
            }
            var ago: RuleDuration?
            if let text = entry["modified"] as? String {
                guard let parsed = try? RuleDuration(parsing: text) else { throw fail("modified \"\(text)\" must be a duration like 3d") }
                ago = parsed
            }
            return Fixture.FileEntry(
                path: try inside(path, "files"), size: size, modifiedAgo: ago, text: entry["text"] as? String, sql: entry["sql"] as? String)
        }
    }

    func repos(_ value: Any?) throws -> [Fixture.Repo] {
        try list(value, "git").map { item in
            guard let entry = item as? [String: Any], let repo = entry["repo"] as? String else { throw fail("each git entry needs repo") }
            let worktrees = try list(entry["worktrees"], "git.worktrees").map { raw in
                guard let worktree = raw as? [String: Any], let path = worktree["path"] as? String else {
                    throw fail("each worktree needs path")
                }
                var ago: RuleDuration?
                if let text = worktree["modified"] as? String {
                    guard let parsed = try? RuleDuration(parsing: text) else {
                        throw fail("worktree modified \"\(text)\" must be a duration")
                    }
                    ago = parsed
                }
                return Fixture.Worktree(
                    path: try inside(path, "git.worktrees"), dirty: worktree["dirty"] as? Bool ?? false, modifiedAgo: ago)
            }
            return Fixture.Repo(
                path: try inside(repo, "git.repo"),
                track: try insideAll(strings(entry["track"], "track"), "git.track"),
                worktrees: worktrees
            )
        }
    }

    func symlinks(_ value: Any?) throws -> [Fixture.Symlink] {
        try list(value, "symlinks").map { item in
            guard let entry = item as? [String: Any], let path = entry["path"] as? String, let target = entry["target"] as? String else {
                throw fail("each symlink needs path and target")
            }
            return Fixture.Symlink(path: try inside(path, "symlinks.path"), target: try inside(target, "symlinks.target"))
        }
    }

    func kept(_ value: Any?) throws -> [Fixture.Kept] {
        try list(value, "expect.kept").map { item in
            guard let entry = item as? [String: Any], let path = entry["path"] as? String, let reason = entry["reason"] as? String else {
                throw fail("each kept entry needs path and reason")
            }
            return Fixture.Kept(path: path, reason: reason)
        }
    }
}

public struct FixtureResult: Sendable {
    public let fixture: URL
    public let description: String
    public let passed: Bool
    public let diff: [String]
}

public enum FixtureRunner {
    /// Runs every fixture of a rule, each in its own temporary home folder.
    public static func run(_ rule: LoadedRule) throws -> [FixtureResult] {
        try rule.fixtures.map { try run(rule, fixture: $0) }
    }

    static func run(_ rule: LoadedRule, fixture file: URL) throws -> FixtureResult {
        let fixture = try Fixture.decode(yaml: String(contentsOf: file, encoding: .utf8), file: file)
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("gmsb-fixture-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date()

        try makeFiles(fixture.files, in: home, fixtureFile: file)
        try makeRepos(fixture.gitRepos, in: home)
        for link in fixture.symlinks {
            let url = home.appendingPathComponent(link.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: home.appendingPathComponent(link.target))
        }
        // Dates last: git and file creation touch folders.
        // A folder last changed when its newest file did, as on a real disk.
        var folders: [String: Date] = [:]
        for entry in fixture.files {
            let date = now.addingTimeInterval(-(entry.modifiedAgo?.seconds ?? 0))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: home.appendingPathComponent(entry.path).path)
            var parts = entry.path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                let folder = parts.joined(separator: "/")
                folders[folder] = max(folders[folder] ?? .distantPast, date)
                parts = parts.dropLast()
            }
        }
        for (folder, date) in folders {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: home.appendingPathComponent(folder).path)
        }

        let state = FixedSystemState(
            workingDirectories: fixture.cwds.map { home.appendingPathComponent($0) },
            bundleIDs: Set(fixture.apps),
            installed: Set(fixture.installed),
            programs: fixture.programs.map { home.appendingPathComponent($0) },
            now: now
        )
        let matcher = Matcher(
            home: home,
            projectRoots: fixture.roots.map { home.appendingPathComponent($0) },
            safety: PathSafety(
                home: home, systemRoot: home.appendingPathComponent(Fixture.systemRoot),
                userFolders: home.appendingPathComponent("%user-folders", isDirectory: true)),
            // The fake home has no privacy guards, so fixtures read it as if this Mac had Full Disk Access.
            access: DiskAccess(home: home, fullDiskAccess: true),
            toolsOutsideHome: false
        )
        let findings = Scanner.scan(rule, matcher: matcher, state: state).compactMap { event -> Finding? in
            if case .finding(let finding) = event { return finding }
            return nil
        }
        let diff = compare(fixture, findings: findings, home: home)
        return FixtureResult(fixture: file, description: fixture.description, passed: diff.isEmpty, diff: diff)
    }

    private static func makeFiles(_ files: [Fixture.FileEntry], in home: URL, fixtureFile: URL) throws {
        let fileManager = FileManager.default
        for entry in files {
            let url = home.appendingPathComponent(entry.path)
            guard Guards.isInside(url, home) else {
                throw RuleError(file: fixtureFile, message: "fixture file \(entry.path) leaves the fixture home")
            }
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A file without a size still holds a little data, like any real file.
            if let sql = entry.sql {
                let made = ProcessRunner.run("/usr/bin/sqlite3", [url.path, sql.replacingOccurrences(of: "{home}", with: home.path)])
                guard made?.status == 0 else {
                    throw RuleError(file: fixtureFile, message: "fixture database \(entry.path) could not be made")
                }
                continue
            }
            fileManager.createFile(atPath: url.path, contents: Data(Self.withDates(entry.text ?? "x").utf8))
            if let size = entry.size {
                let handle = try FileHandle(forWritingTo: url)
                try handle.write(contentsOf: Data(repeating: 0x61, count: Int(min(size, 1 << 16))))
                // The blocks are reserved, not written, so the file takes its size on disk without the time to fill it,
                // like a real file and unlike a sparse one.
                var store = fstore_t(
                    fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: Int32(F_PEOFPOSMODE), fst_offset: 0, fst_length: off_t(size),
                    fst_bytesalloc: 0)
                _ = fcntl(handle.fileDescriptor, F_PREALLOCATE, &store)
                try handle.truncate(atOffset: UInt64(size))
                try handle.close()
            }
        }
    }

    /// `{ago:120d}` in fixture text becomes that long before now as an ISO 8601 date, so dated fixtures never go stale.
    static func withDates(_ text: String) -> String {
        let pattern = /\{ago:(\d+)d\}/
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return text.replacing(pattern) { match in
            formatter.string(from: Date().addingTimeInterval(-Double(Int(match.1) ?? 0) * 86_400))
        }
    }

    private static func makeRepos(_ repos: [Fixture.Repo], in home: URL) throws {
        let fileManager = FileManager.default
        for repo in repos {
            let dir = home.appendingPathComponent(repo.path, isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try git(["init", "-q", "-b", "main"], in: dir)
            if !repo.track.isEmpty {
                try git(["add", "-f", "--"] + repo.track, in: dir)
                try git(["commit", "-q", "-m", "fixture"], in: dir)
            } else if !repo.worktrees.isEmpty {
                try git(["commit", "-q", "--allow-empty", "-m", "fixture"], in: dir)
            }
            for (index, worktree) in repo.worktrees.enumerated() {
                let target = home.appendingPathComponent(worktree.path, isDirectory: true)
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try git(["worktree", "add", "-q", "-b", "fixture-wt-\(index)", target.path], in: dir)
                if worktree.dirty {
                    try "work in progress".write(to: target.appendingPathComponent("wip.txt"), atomically: true, encoding: .utf8)
                }
                if let ago = worktree.modifiedAgo {
                    let date = Date().addingTimeInterval(-ago.seconds)
                    for child in try fileManager.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) {
                        try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: child.path)
                    }
                }
            }
        }
    }

    private static func compare(_ fixture: Fixture, findings: [Finding], home: URL) -> [String] {
        func relative(_ path: String) -> String {
            let inHome = String(URL(fileURLWithPath: path).standardizedFileURL.path.dropFirst(home.standardizedFileURL.path.count + 1))
            return inHome.hasPrefix(Fixture.systemRoot + "/") ? String(inHome.dropFirst(Fixture.systemRoot.count)) : inHome
        }
        let actualFound = Set(findings.filter { $0.keptReason == nil }.map { relative($0.path) })
        let actualKept = Set(findings.compactMap { finding in finding.keptReason.map { "\(relative(finding.path)) (\($0.rawValue))" } })
        let expectedFound = Set(fixture.found)
        let expectedKept = Set(fixture.kept.map { "\($0.path) (\($0.reason))" })

        var diff: [String] = []
        diff += expectedFound.subtracting(actualFound).sorted().map { "expected found, not found: \($0)" }
        diff += actualFound.subtracting(expectedFound).sorted().map { "found but not expected: \($0)" }
        diff += expectedKept.subtracting(actualKept).sorted().map { "expected kept, not kept: \($0)" }
        diff += actualKept.subtracting(expectedKept).sorted().map { "kept but not expected: \($0)" }
        return diff
    }

    private static func git(_ args: [String], in dir: URL) throws {
        let identity = ["-c", "user.name=gmsb", "-c", "user.email=fixtures@givemyspaceback.invalid", "-c", "commit.gpgsign=false"]
        guard let result = Git.run(in: dir, identity + args), result.status == 0 else {
            throw RuleError(file: dir, message: "git \(args.joined(separator: " ")) failed in fixture")
        }
    }
}
