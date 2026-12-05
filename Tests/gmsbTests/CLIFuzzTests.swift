import Foundation
import Platform
import TestSupport
import Testing

/// The `gmsb` command line, run with random commands and arguments in a fake home: scan, remove found and made-up ids
/// in either mode, Never Clean edits, rule and note checks, folders that climb out with `..` or name places outside.
/// Three guards keep this Mac out of it. Only rules that search the home are given, so nothing on this Mac is ever
/// found; only ids of findings in the test's own folders are passed to `remove`; and it runs in a sandbox that lets it write only to
/// temporary folders, start no other program, use no network and never ask for an administrator password. It never
/// crashes or hangs, and removes nothing outside the home or that no rule finds.
@Suite(.serialized) struct CLIFuzzTests {
    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let binary = repo.appendingPathComponent(".build/debug/gmsb").resolvingSymlinksInPath()

    private struct Run {
        let status: Int32
        let crashed: Bool
        let output: String
    }

    /// Runs gmsb in `home`, inside the sandbox, for at most a minute.
    private func gmsb(_ arguments: [String], home: URL, rules: URL, sandbox: URL) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        // No shell can pass a NUL byte in an argument, so none is tried.
        process.arguments = ["-f", sandbox.path, Self.binary.path] + arguments.map { $0.replacingOccurrences(of: "\0", with: "") }
        process.currentDirectoryURL = home
        process.environment = [
            "HOME": home.path, "GMSB_RULES": rules.path, "PATH": "/usr/bin:/bin",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
        ]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        try process.run()
        let data = LockedArray<Data>([Data()])
        let reader = Thread { data.set(0, out.fileHandleForReading.readDataToEndOfFile()) }
        reader.start()
        let deadline = Date().addingTimeInterval(60)
        while process.isRunning && Date() < deadline { usleep(5_000) }
        let hung = process.isRunning
        if hung { process.terminate() }
        process.waitUntilExit()
        while !reader.isFinished { usleep(1_000) }
        #expect(!hung, "gmsb \(arguments) still running after a minute")
        return Run(
            status: process.terminationStatus, crashed: process.terminationReason == .uncaughtSignal && !hung,
            output: String(decoding: data.values[0], as: UTF8.self))
    }

    private func sandbox(in dir: TempDir) throws -> URL {
        let profile = """
            (version 1)
            (allow default)
            (deny file-write* (subpath "/"))
            (deny file-read-data (subpath "/Users") (subpath "/Volumes"))
            (allow file-read-data (subpath "\(Self.binary.deletingLastPathComponent().path)"))
            (allow file-write* (subpath "/private/var/folders") (subpath "/dev"))
            (deny process-exec)
            (allow process-exec (literal "/usr/bin/sandbox-exec") (literal "\(Self.binary.path)"))
            (deny network*)
            (deny mach-lookup (global-name "com.apple.authd") (global-name "com.apple.security.authhost"))
            """
        return try dir.write("cli.sb", profile)
    }

    /// Random arguments for one run, from the ids the last scan printed and places in and out of the home.
    private func arguments(_ fuzz: inout Fuzz, ids: [String], places: [String]) -> [String] {
        func place() -> String { fuzz.bool() ? fuzz.pick(places) : fuzz.string(maxPieces: 3) }
        var args: [String]
        switch fuzz.int(0..<9) {
        case 0, 1: args = ["scan", "--json"]
        case 2, 3:
            args =
                ["remove"]
                + (0..<fuzz.int(0..<4)).map { _ in fuzz.int(0..<4) > 0 && !ids.isEmpty ? fuzz.pick(ids) : fuzz.string(maxPieces: 3) }
            if fuzz.bool() { args += ["--mode", fuzz.pick(["trash", "delete", "both", ""])] }
            if fuzz.int(0..<4) == 0 { args.append("--dry-run") }
        // Places on this Mac only as text in the Never Clean list, never as a folder to read.
        case 4:
            let value = fuzz.bool() ? place() : fuzz.pick(["/", "/Users", "/System", "../..", "~/../.."])
            args = ["protect", fuzz.pick(["add", "remove", "list"]), fuzz.pick(["--path", "--name", "--rule", "--bogus"]), value]
        case 5: args = ["rules", fuzz.pick(["list", "lint", "test", "nope"])]
        case 6: args = ["notes", "lint"] + (fuzz.bool() ? [place()] : [])
        case 7: args = ["scan", "--category", fuzz.pick(["developer", "app-caches", "ai-tools", fuzz.string(maxPieces: 2)])]
        default:
            args = (0..<fuzz.int(0..<5)).map { _ in
                fuzz.bool() ? fuzz.pick(["scan", "remove", "--json", "--root", "-h", "--version"]) : place()
            }
        }
        if fuzz.int(0..<3) == 0, args.first == "scan" || args.first == "remove" { args += ["--root", place()] }
        return args
    }

    /// A home with two things rules find and one they never do, a link out, and a project outside it.
    private func fill(home: URL, outside: URL) throws {
        func write(_ url: URL, _ text: String) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        for root in [home.appendingPathComponent("code/site"), outside.appendingPathComponent("site")] {
            try write(root.appendingPathComponent("next.config.mjs"), "x")
            try write(root.appendingPathComponent(".next/cache/a.bin"), String(repeating: "a", count: 40_000))
        }
        try write(home.appendingPathComponent(".bun/install/cache/x.js"), String(repeating: "c", count: 30_000))
        try write(home.appendingPathComponent("Documents/thesis.txt"), "t")
        try write(outside.appendingPathComponent("keep/precious.txt"), "p")
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("code/out"), withDestinationURL: outside.appendingPathComponent("keep"))
    }

    /// Only rules that search the home: never one for macOS's own folders, which are the same in every home.
    private func homeRules(in dir: TempDir) throws -> URL {
        let rules = dir.path("rules")
        for rule in ["developer/bun-install-cache", "developer/nextjs-build-output"] {
            let target = rules.appendingPathComponent(rule)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: Self.repo.appendingPathComponent("rules/\(rule)"), to: target)
        }
        return rules
    }

    /// A folder argument that leads out of the test's folders, through `..` or a place like `/`, becomes the outside
    /// folder: reading a whole disk is slow, not wrong, and this Mac's folders stay out of the test.
    private func contained(_ args: [String], in dir: TempDir, home: URL, outside: URL) -> [String] {
        guard args.first != "protect" else { return args }
        let base = dir.url.standardizedFileURL.resolvingSymlinksInPath().path
        return args.map { arg in
            guard arg.hasPrefix("/") || arg.hasPrefix("~") || arg.contains("..") else { return arg }
            let expanded = arg.hasPrefix("~") ? home.path + arg.dropFirst() : arg
            let resolved = URL(fileURLWithPath: expanded, relativeTo: home).standardizedFileURL.resolvingSymlinksInPath().path
            return resolved == base || resolved.hasPrefix(base + "/") ? arg : outside.path
        }
    }

    @Test func randomCommandsNeverCrashHangOrRemoveWhatTheyShouldNot() throws {
        #expect(FileManager.default.isExecutableFile(atPath: Self.binary.path), "build gmsb first")
        var fuzz = Fuzz(seed: 71)
        var (scannedSome, removedSome) = (false, false)
        for _ in 0..<max(2, Fuzz.rounds / 150) {
            let dir = try TempDir()
            let home = dir.path("home")
            let outside = dir.path("outside")
            try fill(home: home, outside: outside)
            let profile = try sandbox(in: dir)
            let rules = try homeRules(in: dir)
            let places = [
                home.path, outside.path, "~", "~/code", "~/..", home.path + "/code/..", outside.path + "/site",
                home.path + "/code/out", "",
            ]
            var ids: [String] = []
            for step in 0..<12 {
                // Each home starts with a scan and a removal of what it found, then goes random.
                let args =
                    switch step {
                    case 0: ["scan", "--json"]
                    case 1: ["remove"] + ids
                    default: contained(arguments(&fuzz, ids: ids, places: places), in: dir, home: home, outside: outside)
                    }
                let run = try gmsb(args, home: home, rules: rules, sandbox: profile)
                #expect(!run.crashed, "gmsb \(args) crashed: \(run.output.suffix(400))")
                if ProcessInfo.processInfo.environment["GMSB_CLI_LOG"] != nil, args.first == "remove" {
                    print("CLI", args, run.status, run.output.prefix(300))
                }
                if args.starts(with: ["scan", "--json"]), run.status == 0,
                    let list = try? JSONSerialization.jsonObject(with: Data(run.output.utf8)) as? [[String: Any]]
                {
                    // Only findings in this test's own folders: the home, and the outside folder a --root can point at.
                    let mine = [dir.url.path, "/private" + dir.url.path]
                    func isMine(_ item: [String: Any]) -> Bool { mine.contains { (item["path"] as? String ?? "/").hasPrefix($0 + "/") } }
                    #expect(list.allSatisfy(isMine), "a scan found something on this Mac outside the test's folders")
                    ids = list.filter(isMine).compactMap { $0["id"] as? String }
                    scannedSome = scannedSome || !ids.isEmpty
                }
            }
            #expect(
                FileManager.default.fileExists(atPath: outside.appendingPathComponent("keep/precious.txt").path),
                "a link out of the home was followed")
            #expect(
                FileManager.default.fileExists(atPath: outside.appendingPathComponent("site/.next/cache/a.bin").path),
                "removed outside the home")
            #expect(
                FileManager.default.fileExists(atPath: home.appendingPathComponent("Documents/thesis.txt").path),
                "removed what no rule finds")
            removedSome =
                removedSome || !FileManager.default.fileExists(atPath: home.appendingPathComponent(".bun/install/cache").path)
                || !FileManager.default.fileExists(atPath: home.appendingPathComponent("code/site/.next").path)
        }
        #expect(scannedSome && removedSome, "scans found items and removals ran, so the checks above were tested")
    }
}
