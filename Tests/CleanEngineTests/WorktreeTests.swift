import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

/// A main repo with three worktrees: clean and merged, dirty, and one with a commit only it has.
struct WorktreeWorld {
    let home: TempDir
    let repo: URL

    init() throws {
        home = try TempDir()
        repo = try home.mkdir("code/app")
        try home.write("code/app/README.md", "hello")
        try git(["init", "-q", "-b", "main"], in: repo)
        try git(["add", "README.md"], in: repo)
        try git(["commit", "-q", "-m", "init"], in: repo)
        for name in ["merged", "dirty", "unique", "locked"] {
            try git(["worktree", "add", "-q", "-b", "wt-\(name)", ".claude/worktrees/\(name)"], in: repo)
        }
        try home.write("code/app/.claude/worktrees/dirty/new.txt", "work in progress")
        let unique = home.path("code/app/.claude/worktrees/unique")
        try home.write("code/app/.claude/worktrees/unique/feature.txt", "feature")
        try git(["add", "feature.txt"], in: unique)
        try git(["commit", "-q", "-m", "feature"], in: unique)
        try git(["worktree", "lock", ".claude/worktrees/locked"], in: repo)
    }

    func candidate(_ name: String) -> Candidate {
        Candidate(url: home.path("code/app/.claude/worktrees/\(name)"), projectRoot: repo)
    }

    var matcher: Matcher {
        Matcher(home: home.url, projectRoots: [home.path("code")], safety: PathSafety(home: home.url))
    }

    /// Scans with a Claude worktrees rule and removes the finding for `name`.
    func remove(_ name: String, mode: RemovalMode) throws -> RemovalOutcome {
        let yaml = """
            id: ai.claude.worktrees
            name: Claude Code worktrees
            version: 1
            category: ai-tools
            description: Worktrees.
            safety: safe
            find:
              project-paths: [.claude/worktrees/*]
            keep-if:
              - uncommitted-changes
              - unique-commits
              - worktree-locked
            """
        try home.write("rules/ai-tools/claude-worktrees/rule.yaml", yaml)
        let rules = RuleLoader.load(packs: home.path("rules"), custom: nil).rules
        let findings = Scanner.scan(rules[0], matcher: matcher, state: FixedSystemState()).compactMap { event -> Finding? in
            if case .finding(let finding) = event { return finding }
            return nil
        }
        let finding = try #require(findings.first { $0.path.hasSuffix("worktrees/\(name)") && $0.keptReason == nil })
        let remover = Remover(
            rules: rules, matcher: matcher, state: FixedSystemState(), safety: PathSafety(home: home.url),
            trash: .folder(home.path(".test-trash")))
        return try #require(remover.remove([finding], mode: mode, dryRun: false).first)
    }

    var worktreeList: String {
        ProcessRunner.run("/usr/bin/git", ["-C", repo.path, "worktree", "list", "--porcelain"])?.output ?? ""
    }
}

@Suite(.serialized) struct WorktreeTests {
    let guards: [GuardSpec] = [.uncommittedChanges, .uniqueCommits, .worktreeLocked]

    @Test func projectPathsFindWorktreesInsideGitProjects() throws {
        let world = try WorktreeWorld()
        try world.home.write("code/notgit/.claude/worktrees/x/a")

        let found = world.matcher.candidates(for: .projectPaths([".claude/worktrees/*"])).found

        #expect(found.map(\.url.lastPathComponent).sorted() == ["dirty", "locked", "merged", "unique"])
        #expect(found.allSatisfy { $0.projectRoot?.lastPathComponent == "app" })
    }

    @Test func cleanMergedWorktreeIsNotKept() throws {
        let world = try WorktreeWorld()
        #expect(Guards.keepReason(for: world.candidate("merged"), guards: guards, state: FixedSystemState()) == nil)
    }

    @Test func uncommittedWorkIsKept() throws {
        let world = try WorktreeWorld()
        #expect(Guards.keepReason(for: world.candidate("dirty"), guards: guards, state: FixedSystemState()) == .uncommittedChanges)
    }

    @Test func commitsOnlyInThisWorktreeAreKept() throws {
        let world = try WorktreeWorld()
        #expect(Guards.keepReason(for: world.candidate("unique"), guards: guards, state: FixedSystemState()) == .uniqueCommits)
    }

    @Test func lockedWorktreeIsKept() throws {
        let world = try WorktreeWorld()
        #expect(Guards.keepReason(for: world.candidate("locked"), guards: guards, state: FixedSystemState()) == .worktreeLocked)
    }

    @Test func folderThatIsNotAWorktreeIsKept() throws {
        let world = try WorktreeWorld()
        try world.home.write("code/app/.claude/worktrees/plain/file.txt")
        let candidate = world.candidate("plain")
        #expect(
            Guards.keepReason(for: candidate, guards: guards, state: FixedSystemState()) == .uncommittedChanges,
            "git state that cannot be read must keep the folder")
    }

    @Test func fullCloneIsNeverTreatedAsAWorktree() throws {
        let world = try WorktreeWorld()
        let clone = world.home.path("code/app/.claude/worktrees/clone")
        try git(["clone", "-q", world.repo.path, clone.path], in: world.home.url)
        try git(["branch", "side"], in: clone)
        let candidate = world.candidate("clone")
        #expect(
            Guards.keepReason(for: candidate, guards: guards, state: FixedSystemState()) != nil,
            "a full clone holds its own branches, stash and reflog")
    }

    @Test func activityIsJudgedPerWorktreeNotForTheWholeRepo() throws {
        let world = try WorktreeWorld()
        let found = world.matcher.candidates(for: .projectPaths([".claude/worktrees/*"])).found
        let merged = try #require(found.first { $0.url.lastPathComponent == "merged" })
        let old = Date().addingTimeInterval(-3 * 86_400)
        for child in try FileManager.default.contentsOfDirectory(at: merged.url, includingPropertiesForKeys: nil) {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: child.path)
        }
        try world.home.write("code/app/README.md", "edited just now")
        let shellInMainRepo = FixedSystemState(workingDirectories: [world.repo])

        #expect(
            Guards.keepReason(for: merged, guards: [.inUse, .openedWithin(RuleDuration(seconds: 86_400))], state: shellInMainRepo) == nil)

        let agentInWorktree = FixedSystemState(workingDirectories: [merged.url])
        #expect(Guards.keepReason(for: merged, guards: [.inUse], state: agentInWorktree) == .inUse)
        try world.home.write("code/app/.claude/worktrees/merged/README.md", "edited in the worktree")
        #expect(
            Guards.keepReason(for: merged, guards: [.openedWithin(RuleDuration(seconds: 86_400))], state: FixedSystemState())
                == .openedWithin)
    }

    @Test func initializedSubmodulesKeepTheWorktree() throws {
        let world = try WorktreeWorld()
        let library = try world.home.mkdir("code/lib")
        try world.home.write("code/lib/lib.txt", "lib")
        try git(["init", "-q", "-b", "main"], in: library)
        try git(["add", "lib.txt"], in: library)
        try git(["commit", "-q", "-m", "lib"], in: library)
        let merged = world.home.path("code/app/.claude/worktrees/merged")
        #expect(Guards.keepReason(for: world.candidate("merged"), guards: [.submodules], state: FixedSystemState()) == nil)

        try git(["-c", "protocol.file.allow=always", "submodule", "add", "-q", library.path, "vendor/lib"], in: merged)

        #expect(
            Guards.keepReason(for: world.candidate("merged"), guards: [.submodules], state: FixedSystemState()) == .submodules,
            "removing a worktree with submodules loses their git data")
    }

    @Test func ignoredFilesKeepTheWorktreeButBuildOutputDoesNot() throws {
        let world = try WorktreeWorld()
        try world.home.write("code/app/.git/info/exclude", ".env\nnode_modules/\n")
        try world.home.write("code/app/.claude/worktrees/merged/node_modules/pkg/index.js")
        #expect(Guards.keepReason(for: world.candidate("merged"), guards: guards, state: FixedSystemState()) == nil)

        try world.home.write("code/app/.claude/worktrees/merged/.env", "SECRET=1")
        #expect(
            Guards.keepReason(for: world.candidate("merged"), guards: guards, state: FixedSystemState()) == .uncommittedChanges,
            "an ignored .env exists only here")
    }

    @Test func removingOneWorktreeLeavesOtherMissingWorktreesRegistered() throws {
        let world = try WorktreeWorld()
        try git(["worktree", "add", "-q", "--detach", world.home.path("external/app").path], in: world.repo)
        try FileManager.default.removeItem(at: world.home.path("external/app"))

        _ = try world.remove("merged", mode: .delete)

        #expect(world.worktreeList.contains("external/app"), "its commits stay reachable until the drive comes back")
    }

    @Test func trashedWorktreeStaysRegisteredSoPutBackWorks() throws {
        let world = try WorktreeWorld()

        let outcome = try world.remove("merged", mode: .trash)

        #expect(outcome.status == .trashed)
        #expect(world.worktreeList.contains("worktrees/merged"))
        if let trashed = outcome.trashURL { try? FileManager.default.removeItem(atPath: trashed) }
    }

    @Test func removingAWorktreePrunesItFromTheRepo() throws {
        let world = try WorktreeWorld()
        let yaml = """
            id: ai.claude.worktrees
            name: Claude Code worktrees
            version: 1
            category: ai-tools
            description: Worktrees.
            safety: safe
            find:
              project-paths: [.claude/worktrees/*]
            keep-if:
              - uncommitted-changes
              - unique-commits
              - worktree-locked
            """
        try world.home.write("rules/ai-tools/claude-worktrees/rule.yaml", yaml)
        let rules = RuleLoader.load(packs: world.home.path("rules"), custom: nil)
        #expect(rules.errors.isEmpty, "\(rules.errors)")
        let findings = Scanner.scan(rules.rules[0], matcher: world.matcher, state: FixedSystemState()).compactMap { event -> Finding? in
            if case .finding(let f) = event { return f }
            return nil
        }
        let merged = try #require(findings.first { $0.path.hasSuffix("worktrees/merged") })
        #expect(findings.filter { $0.keptReason == nil }.map(\.path) == [merged.path])

        let remover = Remover(
            rules: rules.rules, matcher: world.matcher, state: FixedSystemState(), safety: PathSafety(home: world.home.url))
        let outcome = try #require(remover.remove([merged], mode: .delete, dryRun: false).first)

        #expect(outcome.status == .deleted)
        let list = ProcessRunner.run("/usr/bin/git", ["-C", world.repo.path, "worktree", "list"])?.output ?? ""
        #expect(!list.contains("worktrees/merged"))
        #expect(list.contains("worktrees/dirty"))
        let branches = ProcessRunner.run("/usr/bin/git", ["-C", world.repo.path, "branch", "--list", "wt-merged"])?.output ?? ""
        #expect(branches.contains("wt-merged"), "the branch stays")
    }
}

@Suite struct FindModifierTests {
    @Test func olderThanKeepsOnlyOldItems() throws {
        let home = try TempDir()
        let now = Date()
        try home.write("chats/a/old.jsonl", modified: now.addingTimeInterval(-100 * 86_400))
        try home.write("chats/a/new.jsonl", modified: now.addingTimeInterval(-2 * 86_400))
        let matcher = Matcher(home: home.url, projectRoots: [], safety: PathSafety(home: home.url))

        let found = matcher.candidates(
            for: .paths(["~/chats/*/*.jsonl"]), modifiers: FindModifiers(olderThan: try RuleDuration(parsing: "90d"), keepNewest: nil),
            now: now, installed: { [] }
        ).found

        #expect(found.map(\.url.lastPathComponent) == ["old.jsonl"])
    }

    @Test func keepNewestLeavesTheNewestOut() throws {
        let home = try TempDir()
        let now = Date()
        for (index, version) in ["2.1.1", "2.1.2", "2.1.3"].enumerated() {
            try home.write("versions/\(version)", "bin", modified: now.addingTimeInterval(Double(index) * 60))
        }
        let matcher = Matcher(home: home.url, projectRoots: [], safety: PathSafety(home: home.url))

        let found = matcher.candidates(
            for: .paths(["~/versions/*"]), modifiers: FindModifiers(olderThan: nil, keepNewest: 1), now: now, installed: { [] }
        )
        .found

        #expect(found.map(\.url.lastPathComponent).sorted() == ["2.1.1", "2.1.2"])
    }

    @Test func decodesModifiersAndNewGuards() throws {
        let yaml = """
            id: ai.claude-code.old-versions
            name: Old Claude Code versions
            version: 1
            category: ai-tools
            description: Old builds.
            safety: safe
            find:
              paths: [~/.local/share/claude/versions/*]
              keep-newest: 1
              older-than: 7d
            keep-if:
              - uncommitted-changes
              - unique-commits
              - worktree-locked
            """
        let rule = try RuleDecoding.decode(yaml: yaml, file: URL(fileURLWithPath: "/r.yaml"))
        #expect(rule.modifiers == FindModifiers(olderThan: try RuleDuration(parsing: "7d"), keepNewest: 1))
        #expect(rule.keepIf == [.uncommittedChanges, .uniqueCommits, .worktreeLocked])
    }
}

@Suite struct WorktreeHistoryOnlyHereTests {
    @Test func aMergedWorktreeStaysWhenGitKeepsStateOnlyItHas() throws {
        for state in ["promisor", "worktree-ref", "bisect", "rewritten"] {
            let world = try WorktreeWorld()
            let merged = world.home.path("code/app/.claude/worktrees/merged")
            #expect(!Worktree.hasUniqueCommits(merged), "\(state): nothing before")
            switch state {
            case "promisor": try git(["config", "remote.origin.promisor", "true"], in: world.repo)
            case "worktree-ref": try git(["update-ref", "refs/worktree/saved", "HEAD"], in: merged)
            case "bisect": try git(["bisect", "start"], in: merged)
            default: try git(["update-ref", "refs/rewritten/onto", "HEAD"], in: merged)
            }
            #expect(Worktree.hasUniqueCommits(merged), "\(state) keeps it")
        }
    }
}
