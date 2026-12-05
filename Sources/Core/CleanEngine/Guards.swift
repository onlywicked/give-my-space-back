public import Foundation
public import Platform
public import RuleFormat

public enum KeepReason: String, Codable, Sendable {
    case gitTracked = "git-tracked"
    case inUse = "in-use"
    case runningFrom = "running-from"
    case ownerRunning = "owner-running"
    case openedWithin = "opened-within"
    case appRunning = "app-running"
    case uncommittedChanges = "uncommitted-changes"
    case uniqueCommits = "unique-commits"
    case worktreeLocked = "worktree-locked"
    case submodules
    case linkedFrom = "linked-from"
    case protected
    /// A manual rule's item: its own tool manages it.
    case manual

    /// Plain words for people.
    public var explanation: String {
        switch self {
        case .manual: "manage it in its own app"
        case .gitTracked: "contains files tracked by git"
        case .inUse: "a running process is using the project"
        case .runningFrom: "a running program runs from it"
        case .ownerRunning: "the app it belongs to is running"
        case .openedWithin: "changed recently"
        case .appRunning: "its app is running"
        case .uncommittedChanges: "it has uncommitted work"
        case .uniqueCommits: "it has commits on no other branch"
        case .worktreeLocked: "the worktree is locked"
        case .submodules: "it has initialized submodules"
        case .linkedFrom: "a command still points to it"
        case .protected: "you asked never to clean it"
        }
    }
}

public enum Guards {
    /// The first guard, in rule order, that says to keep the candidate.
    /// `home` resolves `~/` in guards like `linked-from`; scans pass the matcher's home so fixtures use their fake one.
    public static func keepReason(
        for candidate: Candidate,
        guards: [GuardSpec],
        state: any SystemState,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> KeepReason? {
        for spec in guards {
            switch spec {
            case .gitTracked:
                if isGitTracked(candidate) { return .gitTracked }
            case .inUse:
                if state.processWorkingDirectories().contains(where: { isInside($0, candidate.activityScope) }) { return .inUse }
            case .runningFrom:
                if state.processPaths().contains(where: { isInside($0, candidate.url) }) { return .runningFrom }
            case .ownerRunning:
                let running = state.runningBundleIDs()
                if candidate.url.pathComponents.contains(where: running.contains) { return .ownerRunning }
            case .openedWithin(let duration):
                if let newest = newestModification(for: candidate), state.now().timeIntervalSince(newest) < duration.seconds {
                    return .openedWithin
                }
            case .appRunning(let bundleID):
                if state.runningBundleIDs().contains(bundleID) { return .appRunning }
            case .uncommittedChanges:
                if Worktree.hasUncommittedChanges(candidate.url) { return .uncommittedChanges }
            case .uniqueCommits:
                if Worktree.hasUniqueCommits(candidate.url) { return .uniqueCommits }
            case .worktreeLocked:
                if Worktree.isLocked(candidate.url) { return .worktreeLocked }
            case .submodules:
                if Worktree.hasInitializedSubmodules(candidate.url) { return .submodules }
            case .linkedFrom(let path):
                if isLinked(candidate.url, from: home.appendingPathComponent(String(path.dropFirst(2)))) { return .linkedFrom }
            }
        }
        return nil
    }

    /// Whether the symlink at `link` resolves to `item` or to something inside it.
    static func isLinked(_ item: URL, from link: URL) -> Bool {
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil else { return false }
        return isInside(link.resolvingSymlinksInPath(), item.resolvingSymlinksInPath())
    }

    package static func isInside(_ path: URL, _ folder: URL) -> Bool {
        let a = path.standardizedFileURL.pathComponents
        let b = folder.standardizedFileURL.pathComponents
        return a.count >= b.count && Array(a.prefix(b.count)) == b
    }

    private static func isGitTracked(_ candidate: Candidate) -> Bool {
        let repo = candidate.projectRoot ?? candidate.url.deletingLastPathComponent()
        guard isInside(candidate.url, repo) else { return false }
        let relative = candidate.url.standardizedFileURL.pathComponents.dropFirst(repo.standardizedFileURL.pathComponents.count).joined(
            separator: "/")
        guard let result = Git.run(in: repo, ["ls-files", "--", relative.isEmpty ? "." : relative]),
            result.status == 0
        else { return false }
        return !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Entries tools touch without the person working on the project (git fetch, Finder).
    static let ignoredForActivity: Set<String> = [".git", ".DS_Store"]

    /// Newest modification among the project's direct children (excluding the found folder),
    /// or among the found folder's own children for `paths` rules.
    private static func newestModification(for candidate: Candidate) -> Date? {
        let folder = candidate.activityScope
        let children =
            (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: []
            )) ?? []
        return
            children
            // In a project, the found folder's own changes are not project activity.
            .filter {
                folder.standardizedFileURL == candidate.url.standardizedFileURL
                    || $0.standardizedFileURL != candidate.url.standardizedFileURL
            }
            .filter { !ignoredForActivity.contains($0.lastPathComponent) }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
    }
}

/// Git checks for a worktree folder. Anything that cannot be read counts as a reason to keep.
enum Worktree {
    static func git(_ dir: URL, _ args: [String]) -> ProcessRunner.Result? {
        Git.run(in: dir, args)
    }

    /// Ignored folders that are only build output or caches; anything else ignored (like `.env`) keeps the worktree.
    static let rebuildable: Set<String> = [
        "node_modules", ".next", ".nuxt", ".turbo", ".cache", ".parcel-cache", "dist", "build", ".build", "target",
        "DerivedData", "Pods", "__pycache__", ".pytest_cache", ".venv", "venv", "coverage", ".gradle", ".DS_Store",
    ]

    /// Git's own folder for a linked worktree (`<main>/.git/worktrees/<name>`), read from the worktree's `.git` file.
    /// Nil for anything else, including a full clone, whose `.git` is a folder holding its own branches and history.
    static func adminDirectory(of dir: URL) -> URL? {
        let marker = dir.appendingPathComponent(".git")
        guard let values = try? marker.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true,
            let text = try? String(contentsOf: marker, encoding: .utf8), text.hasPrefix("gitdir: ")
        else { return nil }
        let path = text.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
        let admin = URL(fileURLWithPath: path, relativeTo: dir).standardizedFileURL
        guard admin.deletingLastPathComponent().lastPathComponent == "worktrees",
            FileManager.default.fileExists(atPath: admin.appendingPathComponent("gitdir").path)
        else { return nil }
        return admin
    }

    static func isLinkedWorktree(_ dir: URL) -> Bool { adminDirectory(of: dir) != nil }

    /// Uncommitted, untracked, or ignored files that are not build output. A folder that is not a linked worktree counts too.
    static func hasUncommittedChanges(_ dir: URL) -> Bool {
        guard isLinkedWorktree(dir),
            let result = git(dir, ["status", "--porcelain", "--untracked-files=normal", "--ignored=traditional"]),
            result.status == 0
        else { return true }
        return result.output.split(separator: "\n").contains { line in
            guard line.hasPrefix("!! ") else { return true }
            let components = line.dropFirst(3).split(separator: "/").map(String.init)
            return !components.contains { rebuildable.contains($0) }
        }
    }

    static func hasUniqueCommits(_ dir: URL) -> Bool {
        guard isLinkedWorktree(dir) else { return true }
        if keepsStateOnlyHere(dir) { return true }
        let branch = git(dir, ["symbolic-ref", "-q", "--short", "HEAD"])
        var args = ["rev-list", "--count", "HEAD", "--not"]
        if let name = branch?.output.trimmingCharacters(in: .whitespacesAndNewlines), branch?.status == 0, !name.isEmpty {
            args.append("--exclude=\(name)")
        }
        args += ["--branches", "--remotes", "--tags"]
        guard let result = git(dir, args), result.status == 0,
            let count = Int(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return true }
        return count > 0
    }

    /// What git keeps that the branch list does not show: a partial clone, whose commits may not all be
    /// here; refs of this worktree only (`refs/worktree/*`); a bisect in progress; or a rebase's `refs/rewritten/*`.
    /// Anything git cannot answer counts as a reason to keep.
    static func keepsStateOnlyHere(_ dir: URL) -> Bool {
        if let partial = git(dir, ["config", "--get-regexp", #"^(extensions\.partialclone|remote\..*\.promisor)$"#]) {
            if partial.status == 0, !partial.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
            if partial.status > 1 { return true }
        }
        guard let refs = git(dir, ["for-each-ref", "--format=%(refname)", "refs/worktree/", "refs/bisect/", "refs/rewritten/"]),
            refs.status == 0
        else { return true }
        if !refs.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let admin = adminDirectory(of: dir) else { return true }
        return ["BISECT_LOG", "BISECT_START", "rebase-merge", "rebase-apply"].contains {
            FileManager.default.fileExists(atPath: admin.appendingPathComponent($0).path)
        }
    }

    /// `git submodule status` marks a submodule that is not checked out with a leading `-`; any other line is initialized.
    static func hasInitializedSubmodules(_ dir: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(".gitmodules").path) else { return false }
        guard let result = git(dir, ["submodule", "status", "--recursive"]), result.status == 0 else { return true }
        return result.output.split(separator: "\n").contains { !$0.hasPrefix("-") }
    }

    static func isLocked(_ dir: URL) -> Bool {
        guard let result = git(dir, ["worktree", "list", "--porcelain"]), result.status == 0 else { return true }
        let target = dir.resolvingSymlinksInPath().standardizedFileURL.path
        for block in result.output.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n").map(String.init)
            guard let first = lines.first, first.hasPrefix("worktree ") else { continue }
            let path = URL(fileURLWithPath: String(first.dropFirst("worktree ".count))).resolvingSymlinksInPath().standardizedFileURL.path
            if path == target { return lines.contains { $0 == "locked" || $0.hasPrefix("locked ") } }
        }
        return false
    }

    /// After a worktree folder is deleted, removes only its own record from the main repository, so the branch is free
    /// again. Never prunes other worktrees: one on an unmounted drive must keep its record and its commits reachable.
    static func forget(adminDirectory admin: URL, removedWorktree worktree: URL) {
        guard let recorded = try? String(contentsOf: admin.appendingPathComponent("gitdir"), encoding: .utf8) else { return }
        let target = worktree.appendingPathComponent(".git").standardizedFileURL.path
        let points = URL(fileURLWithPath: recorded.trimmingCharacters(in: .whitespacesAndNewlines)).standardizedFileURL.path
        guard points == target || points == worktree.resolvingSymlinksInPath().appendingPathComponent(".git").path else { return }
        try? FileManager.default.removeItem(at: admin)
    }
}
