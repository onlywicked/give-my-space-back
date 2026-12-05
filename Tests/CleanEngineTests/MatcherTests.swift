import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

@Suite struct MatcherTests {
    private func matcher(_ home: TempDir, roots: [String] = ["code"]) -> Matcher {
        Matcher(home: home.url, projectRoots: roots.map { home.path($0) }, safety: PathSafety(home: home.url))
    }

    @Test func pathsGlobExpandsUnderHome() throws {
        let home = try TempDir()
        try home.write(".gradle/caches/a.bin")
        try home.write("Library/Caches/com.x.one/a")
        try home.write("Library/Caches/com.x.two/a")
        try home.write("Library/Caches/com.y.three/a")

        let found = matcher(home).candidates(for: .paths(["~/.gradle/caches", "~/Library/Caches/com.x.*", "~/missing"])).found

        #expect(found.map { $0.url.lastPathComponent }.sorted() == ["caches", "com.x.one", "com.x.two"])
        #expect(found.allSatisfy { $0.projectRoot == nil })
    }

    @Test func starDoesNotMatchHiddenFiles() throws {
        let home = try TempDir()
        try home.write(".local/share/claude/versions/2.1.300")
        try home.write(".local/share/claude/versions/.DS_Store")

        let found = matcher(home).candidates(for: .paths(["~/.local/share/claude/versions/*"])).found

        #expect(found.map(\.url.lastPathComponent) == ["2.1.300"])
    }

    @Test func guardedFoldersAreNeverExpandedWithoutDiskAccess() throws {
        let home = try TempDir()
        try home.write("Library/Containers/com.other/Data/Library/Caches/x")
        try home.write("Library/Caches/com.other/x")
        let matcher = Matcher(
            home: home.url, projectRoots: [], safety: PathSafety(home: home.url),
            access: DiskAccess(home: home.url, fullDiskAccess: false))

        let result = matcher.candidates(for: .paths(["~/Library/Containers/*/Data/Library/Caches", "~/Library/Caches/*"]))

        #expect(result.found.map(\.url.lastPathComponent) == ["com.other"])
        #expect(result.found.allSatisfy { !$0.url.path.contains("/Containers/") })
    }

    @Test func doubleStarMatchesAnyDepth() throws {
        let home = try TempDir()
        try home.write("Library/Logs/a/b/old.log")
        try home.write("Library/Logs/c/old.log")

        let found = matcher(home).candidates(for: .paths(["~/Library/Logs/**/old.log"])).found

        #expect(found.count == 2)
    }

    @Test func directoryNextToMarker() throws {
        let home = try TempDir()
        try home.write("code/a/next.config.mjs")
        try home.write("code/a/.next/cache/x")
        try home.write("code/b/.next/cache/x")

        let found = matcher(home).candidates(for: .directory(name: ".next", nextToAny: ["next.config.js", "next.config.mjs"])).found

        #expect(found.count == 1)
        #expect(found.first?.url.path.hasSuffix("code/a/.next") == true)
        #expect(found.first?.projectRoot?.lastPathComponent == "a")
    }

    @Test func doesNotDescendIntoFound() throws {
        let home = try TempDir()
        try home.write("code/a/package.json")
        try home.write("code/a/node_modules/x/package.json")
        try home.write("code/a/node_modules/x/node_modules/y/index.js")

        let found = matcher(home).candidates(for: .directory(name: "node_modules", nextToAny: ["package.json"])).found

        #expect(found.count == 1)
    }

    @Test func depthLimit() throws {
        let home = try TempDir()
        try home.write("code/1/2/3/4/5/6/Cargo.toml")
        try home.write("code/1/2/3/4/5/6/target/x")
        try home.write("code/1/2/3/4/5/6/7/Cargo.toml")
        try home.write("code/1/2/3/4/5/6/7/target/x")

        let found = matcher(home).candidates(for: .directory(name: "target", nextToAny: ["Cargo.toml"])).found

        #expect(found.map(\.url.path).map { $0.hasSuffix("6/target") } == [true])
    }

    @Test func unreadableRootIsReportedNotFatal() throws {
        let home = try TempDir()
        try home.write("locked/a/package.json")
        try home.write("code/b/package.json")
        try home.write("code/b/node_modules/x")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home.path("locked").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path("locked").path) }

        let result = matcher(home, roots: ["locked", "code"]).candidates(for: .directory(name: "node_modules", nextToAny: ["package.json"]))

        #expect(result.found.count == 1)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.contains("locked") == true)
    }

    @Test func symlinkedProjectIsSkipped() throws {
        let home = try TempDir()
        let outside = try TempDir()
        try outside.write("p/package.json")
        try outside.write("p/node_modules/x")
        try home.mkdir("code")
        try FileManager.default.createSymbolicLink(at: home.path("code/p"), withDestinationURL: outside.path("p"))

        let found = matcher(home).candidates(for: .directory(name: "node_modules", nextToAny: ["package.json"])).found

        #expect(found.isEmpty)
    }

    @Test func hardLinkedFileIsCountedOnce() throws {
        let home = try TempDir()
        let original = try home.write("store/a.bin", String(repeating: "a", count: 100_000))
        try home.mkdir("store/links")
        try FileManager.default.linkItem(at: original, to: home.path("store/links/b.bin"))
        let single = Sizer.allocatedBytes(of: original)

        let total = Sizer.allocatedBytes(of: home.path("store"))

        #expect(total < single * 2)
        #expect(total >= single)
    }

    @Test func sizingDoesNotFollowSymlinks() throws {
        let home = try TempDir()
        try home.write("outside/big.bin", String(repeating: "a", count: 200_000))
        try home.mkdir("dir")
        try FileManager.default.createSymbolicLink(at: home.path("dir/link"), withDestinationURL: home.path("outside"))

        #expect(Sizer.allocatedBytes(of: home.path("dir")) < 100_000)
    }

    @Test func allocatedBytesCountsSparseFileByAllocation() throws {
        let home = try TempDir()
        let file = try home.write("big.bin", "")
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 1 << 30)
        try handle.close()
        try home.write("small/a.txt", String(repeating: "a", count: 10_000))

        #expect(Sizer.allocatedBytes(of: file) < 1 << 20)
        let small = Sizer.allocatedBytes(of: home.path("small"))
        #expect(small >= 10_000 && small < 1 << 20)
    }

    @Test func foldersTaggedAsCachesAreFoundOnlyWithTheSignature() throws {
        let home = try TempDir()
        let tag = "Signature: 8a477f597d28d172789f06886806bc55\n# This file is a cache directory tag.\n"
        try home.write("code/app/.zig-cache/CACHEDIR.TAG", tag)
        try home.write("code/app/.zig-cache/o/a.o")
        try home.write("code/app/.zig-cache/inner/CACHEDIR.TAG", tag)
        try home.write("code/other/build/CACHEDIR.TAG", "not the signature")
        try home.write("code/app/.git/CACHEDIR.TAG", tag)

        let found = matcher(home).candidates(for: .tagged("CACHEDIR.TAG")).found

        #expect(
            found.map { $0.url.resolvingSymlinksInPath().path } == [home.path("code/app/.zig-cache").resolvingSymlinksInPath().path],
            "one folder: not inside it, not .git, not unsigned")
        #expect(found.first?.projectRoot != nil)
    }

    @Test func aGeneralRuleGivesWayToASpecificOne() {
        func finding(_ rule: String, _ path: String) -> Finding {
            Finding(ruleID: rule, source: "pack", path: path, bytes: 10, safety: .safe, keptReason: nil, identity: nil)
        }
        let specific = finding("dev.rust.target", "/u/code/app/target")
        let sameFolder = finding("dev.cachedir-tagged", "/u/code/app/target")
        let inside = finding("dev.cachedir-tagged", "/u/code/app/target/debug")
        let elsewhere = finding("dev.cachedir-tagged", "/u/code/app/.zig-cache")

        let kept = Finding.withoutOverlaps([sameFolder, specific, inside, elsewhere], general: ["dev.cachedir-tagged"])

        #expect(kept.map(\.path).sorted() == ["/u/code/app/.zig-cache", "/u/code/app/target"])
        #expect(kept.first { $0.path == "/u/code/app/target" }?.ruleID == "dev.rust.target")
    }

    @Test func chatsCountAsGoneOnlyWhenTheirProjectIsGone() throws {
        let home = try TempDir()
        try home.write(".claude/projects/-gone/a.jsonl", "{\"type\":\"x\"}\n{\"cwd\":\"/gmsb-no-such-folder/app\",\"type\":\"user\"}\n")
        try home.write(".claude/projects/-here/b.jsonl", "{\"cwd\":\"/Applications\"}\n")
        try home.write(".claude/projects/-unknown/c.jsonl", "{\"type\":\"summary\"}\n")
        try home.write(".claude/projects/-unplugged/d.jsonl", "{\"cwd\":\"/Volumes/gmsb-no-such-disk/app\"}\n")

        let found = matcher(home).candidates(
            for: .paths(["~/.claude/projects/*/*.jsonl"]),
            modifiers: FindModifiers(recordedPathGone: RecordedPath(file: nil, jsonKeys: ["cwd"])), now: Date(), installed: { [] }
        ).found

        #expect(
            found.map(\.url.lastPathComponent) == ["a.jsonl"], "a project that exists, cannot be read, or is on a disk not plugged in stays"
        )
    }

    @Test func nothingIsCountedTwiceEvenAcrossSpecificRules() {
        func finding(_ rule: String, _ path: String) -> Finding {
            Finding(ruleID: rule, source: "pack", path: path, bytes: 10, safety: .checkFirst, keptReason: nil, identity: nil)
        }
        let folder = finding("ai.claude-code.orphaned-chats", "/u/.claude/projects/-gone")
        let file = finding("ai.claude-code.old-chats", "/u/.claude/projects/-gone/a.jsonl")
        let other = finding("ai.claude-code.old-chats", "/u/.claude/projects/-here/b.jsonl")

        let kept = Finding.withoutOverlaps([file, folder, other], general: [])

        #expect(kept.map(\.path).sorted() == ["/u/.claude/projects/-gone", "/u/.claude/projects/-here/b.jsonl"])
    }

    @Test func aChatIsADuplicateOnlyWhenANewerOneStartsWithAllOfIt() throws {
        let home = try TempDir()
        try home.write(".claude/projects/-app/old.jsonl", "{\"a\":1}\n{\"b\":2}\n")
        try home.write(".claude/projects/-app/new.jsonl", "{\"a\":1}\n{\"b\":2}\n{\"c\":3}\n")
        try home.write(".claude/projects/-app/other.jsonl", "{\"z\":9}\n")
        let old = home.path(".claude/projects/-app/old.jsonl")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: old.path)

        let found = matcher(home).candidates(
            for: .paths(["~/.claude/projects/*/*.jsonl"]), modifiers: FindModifiers(containedInNewer: true), now: Date(),
            installed: { [] }
        ).found

        #expect(found.map(\.url.lastPathComponent) == ["old.jsonl"], "the newer copy and an unrelated chat stay")
    }

    @Test func aToolsFolderIsALeftoverOnlyWhenNeitherItsAppNorItsCommandIsThere() throws {
        let home = try TempDir()
        try home.write(".aider/cache/a")
        try home.write(".continue/index/a")
        try home.write(".codeium/a")
        try home.write(".local/bin/continue")
        try home.write(".tabnine/a")
        try home.write(".vscode/extensions/tabnine.tabnine-vscode-3.1/package.json")
        let tool = { (apps: [String], commands: [String]) in ToolPresence(apps: apps, commands: commands) }
        let matcher = Matcher(home: home.url, projectRoots: [], safety: PathSafety(home: home.url), toolsOutsideHome: false)
        func found(_ path: String, _ presence: ToolPresence) -> [String] {
            matcher.candidates(
                for: .paths([path]), modifiers: FindModifiers(unlessInstalled: presence), now: Date(),
                installed: { ["com.exafunction.windsurf", "com.example.other"] }
            ).found.map(\.url.lastPathComponent)
        }

        #expect(found("~/.aider", tool([], ["aider"])) == [".aider"])
        #expect(found("~/.continue", tool([], ["continue"])).isEmpty, "its command is in ~/.local/bin")
        #expect(found("~/.codeium", tool(["com.exafunction.windsurf"], ["windsurf"])).isEmpty, "its app is installed")
        #expect(
            found("~/.tabnine", ToolPresence(paths: ["~/.vscode/extensions/tabnine.tabnine-vscode-*"])).isEmpty, "its extension is there")
        #expect(
            matcher.candidates(
                for: .paths(["~/.aider"]), modifiers: FindModifiers(unlessInstalled: tool([], ["aider"])), now: Date(), installed: { [] }
            ).found.isEmpty, "without the list of installed apps nothing is called a leftover")
    }
}
