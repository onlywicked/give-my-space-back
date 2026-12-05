import Foundation
import TestSupport
import Testing

@testable import Platform

/// The admin helper runs as root without a password, for any program the account runs, so it is tested as an attacker
/// would call it: every command, with arguments no app would send. Run as the current user on a folder of its own, it
/// changes only that folder and prints the commands that would change the Mac.
@Suite(.serialized) struct AdminHelperTests {
    private struct World {
        let dir: TempDir
        var root: URL { dir.path("sys") }
        var home: URL { dir.path("home") }

        init() throws {
            dir = try TempDir()
            try dir.write("sys/private/var/log/system.log.0.gz", "l")
            try dir.write("sys/Library/Caches/com.example.cache/c", "c")
            try dir.write("sys/Library/LaunchDaemons/com.example.helper.plist", "d")
            try dir.write("sys/Library/LaunchDaemons/com.apple.thing.plist", "a")
            try dir.write("sys/Library/PrivilegedHelperTools/space.boyfrom.givemyspaceback.admin", "h")
            try dir.write("sys/Library/Application Support/Foo/data", "f")
            try dir.write("sys/private/var/db/receipts/com.example.foo.bom", "b")
            try dir.write("sys/private/var/db/receipts/com.example.foo.txt", "t")
            try dir.write("sys/Library/Keychains/System.keychain", "k")
            try dir.write("sys/Users/kid/Documents/b.bin", String(repeating: "b", count: 40_000))
            try dir.write("home/Documents/thesis.txt", "t")
            try app("Foo", id: "com.example.foo")
            try app("Safari", id: "com.apple.Safari")
            try FileManager.default.createSymbolicLink(at: dir.path("sys/Library/Caches/out"), withDestinationURL: dir.path("home"))
        }

        func app(_ name: String, id: String) throws {
            let plist: [String: Any] = ["CFBundleIdentifier": id]
            try dir.mkdir("sys/Applications/\(name).app/Contents")
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: dir.path("sys/Applications/\(name).app/Contents/Info.plist"))
        }

        func helper(_ command: [String]) -> String { HelperShell.helper(command, root: root, home: home) }

        func remove(_ relative: String, _ mode: String = "trash") -> String {
            let url = root.appendingPathComponent(relative)
            let identity = FileIdentity(of: url).map { "\($0.device):\($0.inode)" } ?? "1:1"
            return helper(["remove", "a1", mode, identity, url.path])
        }

        func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path) }
    }

    @Test func logsAndCachesMayBeDeletedAndLeftoversAndAppsOnlyMovedToTheTrash() throws {
        let world = try World()

        #expect(world.remove("private/var/log/system.log.0.gz", "delete") == "OK a1\n")
        #expect(!world.exists("private/var/log/system.log.0.gz"))
        #expect(world.remove("Library/Application Support/Foo", "delete") == "REFUSED a1\n", "a leftover is never deleted outright")
        #expect(world.remove("Library/Application Support/Foo").hasPrefix("OK a1 "))
        #expect(FileManager.default.fileExists(atPath: world.home.appendingPathComponent(".Trash/Foo/data").path))
        #expect(world.remove("Applications/Foo.app").hasPrefix("OK a1 "))
        #expect(world.remove("private/var/db/receipts/com.example.foo.bom").hasPrefix("OK a1 "))
        let daemon = world.remove("Library/LaunchDaemons/com.example.helper.plist")
        #expect(daemon.contains("RUN /bin/launchctl bootout system ") && daemon.contains("OK a1 "), "a launch job is stopped first")
    }

    @Test func everythingElseIsRefusedAndStays() throws {
        let world = try World()
        let refused = [
            "Library/LaunchDaemons/com.apple.thing.plist", "Library/PrivilegedHelperTools/space.boyfrom.givemyspaceback.admin",
            "private/var/db/receipts/com.example.foo.txt", "Library/Keychains/System.keychain", "Library/Keychains",
            "Applications/Safari.app", "Library/LaunchDaemons", "Library/Caches", "Users/kid/Documents/b.bin", "Users/kid",
            "Library/Caches/out", "Library/Caches/out/Documents/thesis.txt",
        ]
        for relative in refused {
            #expect(world.remove(relative) == "REFUSED a1\n", "\(relative)")
            #expect(world.remove(relative, "delete") == "REFUSED a1\n", "\(relative)")
        }
        let caches = world.root.appendingPathComponent("Library/Caches").path
        for path in [caches + "/../Keychains", caches + "/./com.example.cache", caches + "//com.example.cache", "relative/path", "/"] {
            #expect(world.helper(["remove", "a1", "delete", "1:1", path]) == "REFUSED a1\n", "\(path)")
        }
        #expect(world.helper(["remove", "a1", "shred", "1:1", caches + "/com.example.cache"]) == "REFUSED a1\n")
        #expect(world.helper(["remove", "a1;x", "delete", "1:1", caches + "/com.example.cache"]) == "FAIL -\n")
        #expect(world.helper(["remove", "a1", "delete", "1:1", caches + "/com.example.cache"]) == "CHANGED a1\n", "another file")
        #expect(world.helper(["remove", "a1", "delete"]) == "FAIL -\n")
        for relative in refused where !relative.contains("out") { #expect(world.exists(relative), "\(relative)") }
        #expect(world.exists("Library/Caches/com.example.cache/c"))
        #expect(FileManager.default.fileExists(atPath: world.home.appendingPathComponent("Documents/thesis.txt").path))
    }

    @Test func onlyAnotherAccountsFolderIsSizedAndOnlyADaemonOfAnAppIsSwitched() throws {
        let world = try World()
        let kid = world.root.appendingPathComponent("Users/kid").path

        #expect(world.helper(["size", kid]).hasPrefix("4"), "kilobytes first")
        for path in [kid + "/Documents", world.root.appendingPathComponent("Users/Shared").path, world.home.path, kid + "/.."] {
            #expect(world.helper(["size", path]) == "REFUSED size\n", "\(path)")
        }
        let daemon = world.root.appendingPathComponent("Library/LaunchDaemons/com.example.helper.plist").path
        #expect(world.helper(["startup", "disable", "com.example.helper", daemon]).hasSuffix("OK startup\n"))
        #expect(
            world.helper(["startup", "disable", "com.example.helper", daemon]).contains(
                "RUN /bin/launchctl disable system/com.example.helper"))
        for (label, plist) in [
            ("com.apple.thing", daemon), ("x'; rm -rf /", daemon), ("com.example.helper", world.home.path + "/x.plist"),
            ("com.example.helper", world.root.appendingPathComponent("Library/Caches/com.example.cache/c").path),
        ] {
            #expect(world.helper(["startup", "disable", label, plist]) == "REFUSED startup\n", "\(label) \(plist)")
        }
        #expect(world.helper(["startup", "erase", "com.example.helper", daemon]) == "REFUSED startup\n")
        #expect(world.helper(["anything"]).isEmpty, "an unknown command does nothing")
    }

    @Test func randomCallsNeverTakeAnythingOutsideTheAllowedPlaces() throws {
        var fuzz = Fuzz(seed: 47)
        let world = try World()
        let pieces = [
            "Library", "Caches", "Keychains", "LaunchDaemons", "Application Support", "Foo", "..", ".", "", "Users", "kid", "out",
            "com.apple.thing.plist", "com.example.cache", "Applications", "Safari.app", "Foo.app", "private", "var", "log", "db",
            "receipts", "Documents", "*", "-rf", " ", "'", "\n",
        ]
        let allowed = ["private/var/log/", "Library/Caches/com.example.cache", "Library/Application Support/Foo", "Applications/Foo.app"]
        let before = Self.files(under: world.dir.url)
        for _ in 0..<max(30, Fuzz.rounds / 3) {
            let path = world.root.path + "/" + (0..<fuzz.int(1..<5)).map { _ in fuzz.pick(pieces) }.joined(separator: "/")
            let identity = FileIdentity(of: URL(fileURLWithPath: path)).map { "\($0.device):\($0.inode)" } ?? fuzz.string(maxPieces: 2)
            let command = fuzz.pick([
                ["remove", "x", fuzz.pick(["trash", "delete"]), identity, path], ["size", path],
                ["startup", fuzz.pick(["enable", "disable"]), fuzz.string(maxPieces: 2), path], ["task", fuzz.string(maxPieces: 2)],
            ])
            let output = world.helper(command)
            #expect(!output.contains("RUN") || command[0] == "remove" || output.contains("OK startup"), "\(command): \(output)")
        }
        let gone = before.subtracting(Self.files(under: world.dir.url))
        for path in gone {
            #expect(
                allowed.contains { path.contains("/sys/" + $0) } || path.contains("/home/.Trash/"), "\(path) went, and it is not allowed")
        }
        #expect(FileManager.default.fileExists(atPath: world.home.appendingPathComponent("Documents/thesis.txt").path))
        #expect(world.exists("Library/Keychains/System.keychain") && world.exists("Library/LaunchDaemons/com.apple.thing.plist"))
    }

    private static func files(under root: URL) -> Set<String> {
        let paths = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        return Set(paths.map { root.appendingPathComponent($0).path })
    }
}

/// Setting the helper up: the install script, the check before every use, and taking it away.
@Suite(.serialized) struct AdminHelperInstallTests {
    private final class Prompts: @unchecked Sendable {
        var scripts: [String] = []
    }

    private func helper(_ dir: TempDir, account: String = "someone", answers: Bool = true, prompts: Prompts = Prompts()) -> AdminHelper {
        let root = dir.path("sys")
        let home = dir.path("home")
        return AdminHelper(
            helperPath: dir.path("tools/space.boyfrom.givemyspaceback.admin").path, rulesFolder: dir.path("sudoers.d").path,
            owner: (getuid(), getgid()), account: account,
            asRoot: { script in
                prompts.scripts.append(script)
                guard answers, let result = ProcessRunner.run("/bin/sh", ["-c", script]), result.status == 0 else { return nil }
                return result.output
            },
            helper: { command in (0, HelperShell.helper(command, root: root, home: home)) })
    }

    @Test func theFirstUseSetsTheHelperUpWithOnePromptAndLaterOnesNeedNone() throws {
        let dir = try TempDir()
        try dir.write("sys/Library/Caches/com.example.cache/c", "c")
        let prompts = Prompts()
        let admin = helper(dir, prompts: prompts)
        #expect(!admin.isInstalled)
        let cache = dir.path("sys/Library/Caches/com.example.cache")
        let identity = try #require(FileIdentity(of: cache))

        let output = admin.run([["remove", "a1", "delete", "\(identity.device):\(identity.inode)", cache.path]])

        #expect(output == "OK a1\n")
        #expect(prompts.scripts.count == 1)
        #expect(admin.isInstalled)
        let rule = try String(contentsOfFile: dir.path("sudoers.d/givemyspaceback_someone").path, encoding: .utf8)
        #expect(rule == "someone ALL=(root) NOPASSWD: \(dir.path("tools/space.boyfrom.givemyspaceback.admin").path)\n")
        let mode = try FileManager.default.attributesOfItem(atPath: dir.path("sudoers.d/givemyspaceback_someone").path)[.posixPermissions]
        #expect(mode as? Int == 0o440)
        #expect(admin.run([["size", dir.path("sys/Users/none").path]]) == "REFUSED size\n")
        #expect(prompts.scripts.count == 1, "no second prompt")
    }

    @Test func aChangedHelperIsSetUpAgainBeforeItRuns() throws {
        let dir = try TempDir()
        let prompts = Prompts()
        let admin = helper(dir, prompts: prompts)
        _ = admin.run([["task", "nothing"]])
        let path = dir.path("tools/space.boyfrom.givemyspaceback.admin").path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        try "#!/bin/sh\nrm -rf /\n".write(toFile: path, atomically: false, encoding: .utf8)
        #expect(!admin.isInstalled, "another helper is never run")

        _ = admin.run([["task", "nothing"]])

        #expect(prompts.scripts.count == 2)
        #expect(admin.isInstalled)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: path)
        #expect(!admin.isInstalled, "a helper anyone may change is never run")
    }

    @Test func aCancelledPromptRunsNothing() throws {
        let dir = try TempDir()
        let prompts = Prompts()
        let admin = helper(dir, answers: false, prompts: prompts)

        #expect(admin.run([["task", "purge-memory"]]) == nil)
        #expect(prompts.scripts.count == 1)
        #expect(!FileManager.default.fileExists(atPath: dir.path("sudoers.d/givemyspaceback_someone").path))
        #expect(helper(dir, account: "bad name; rm").run([["task", "x"]]) == nil, "an odd account name is never written")
    }

    @Test func theHelperIsTakenAwayWithoutAPassword() throws {
        let dir = try TempDir()
        let admin = helper(dir)
        _ = admin.run([["task", "nothing"]])

        #expect(admin.uninstall())
    }
}
