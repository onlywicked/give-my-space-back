import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

@Suite(.serialized) struct RemoverTests {
    private func scan(_ world: World, busy: Bool = true) async -> [Finding] {
        await Scanner(rules: world.rules, matcher: world.matcher, state: world.state(busy: busy)).runToEnd()
    }

    private func remover(_ world: World, busy: Bool = true, lock: OperationLock? = nil) -> Remover {
        Remover(
            rules: world.rules, matcher: world.matcher, state: world.state(busy: busy), safety: PathSafety(home: world.home.url),
            trash: .folder(world.home.path(".test-trash")), lock: lock ?? OperationLock(url: world.home.path(".test-operation.lock")))
    }

    @Test func anotherProcessHoldingTheLockMakesRemoverSkip() async throws {
        let world = try World()
        let finding = try idle(await scan(world))
        let lockURL = world.home.path("operation.lock")
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        holder.arguments = [
            "-e", "use Fcntl qw(:flock); open(my $f, '>', $ARGV[0]) or die; flock($f, LOCK_EX) or die; print $f 'gmsb'; $f->flush; sleep 5",
            lockURL.path,
        ]
        try holder.run()
        defer { holder.terminate() }
        try await Task.sleep(for: .milliseconds(600))

        let outcomes = remover(world, lock: OperationLock(url: lockURL)).remove([finding], mode: .trash, dryRun: false)

        #expect(outcomes.count == 1)
        #expect(outcomes.allSatisfy { $0.status == .skipped && $0.reason?.hasPrefix("another cleanup is running") == true })
        #expect(FileManager.default.fileExists(atPath: finding.path))
    }

    private func idle(_ findings: [Finding]) throws -> Finding {
        try #require(findings.first { $0.path.hasSuffix("code/idle/.next") })
    }

    @Test func removeTrashMovesItemAndReportsTrashURL() async throws {
        let world = try World()
        let finding = try idle(await scan(world))

        let outcome = try #require(remover(world).remove([finding], mode: .trash, dryRun: false).first)

        #expect(outcome.status == .trashed)
        #expect(outcome.bytesFreedNow == 0)
        #expect(!FileManager.default.fileExists(atPath: finding.path))
        let trashURL = try #require(outcome.trashURL)
        #expect(FileManager.default.fileExists(atPath: trashURL))
        try? FileManager.default.removeItem(atPath: trashURL)
    }

    @Test func removeDeleteFreesBytesNow() async throws {
        let world = try World()
        let finding = try idle(await scan(world))

        let outcome = try #require(remover(world).remove([finding], mode: .delete, dryRun: false).first)

        #expect(outcome.status == .deleted)
        #expect(outcome.bytesFreedNow >= 50_000)
        #expect(!FileManager.default.fileExists(atPath: finding.path))
    }

    @Test func dryRunChangesNothing() async throws {
        let world = try World()
        let finding = try idle(await scan(world))

        let outcome = try #require(remover(world).remove([finding], mode: .delete, dryRun: true).first)

        #expect(outcome.status == .deleted)
        #expect(outcome.dryRun)
        #expect(FileManager.default.fileExists(atPath: finding.path))
    }

    @Test func removeRechecksAndSkipsChangedFinding() async throws {
        let world = try World()
        let finding = try idle(await scan(world, busy: true))

        // The idle project is now in use: a process moved into it after the scan.
        let busyNow = Remover(
            rules: world.rules, matcher: world.matcher,
            state: FixedSystemState(workingDirectories: [world.home.path("code/idle")]),
            safety: PathSafety(home: world.home.url)
        )
        let kept = try #require(busyNow.remove([finding], mode: .delete, dryRun: false).first)
        #expect(kept.status == .skipped)
        #expect(kept.reason == "in-use")
        #expect(FileManager.default.fileExists(atPath: finding.path))

        try FileManager.default.removeItem(atPath: finding.path)
        let missing = try #require(remover(world).remove([finding], mode: .delete, dryRun: false).first)
        #expect(missing.status == .skipped)
        #expect(missing.reason == "missing")
    }

    @Test func keptFindingIsNeverRemoved() async throws {
        let world = try World()
        let busy = try #require(await scan(world).first { $0.path.hasSuffix("code/busy/.next") })

        let outcome = try #require(remover(world, busy: false).remove([busy], mode: .delete, dryRun: false).first)

        #expect(outcome.status == .skipped)
        #expect(FileManager.default.fileExists(atPath: busy.path))
    }

    @Test func findingFromUnknownRuleIsSkipped() async throws {
        let world = try World()
        var finding = try idle(await scan(world))
        finding = Finding(
            ruleID: "dev.gone.rule", source: finding.source, path: finding.path, bytes: finding.bytes, safety: finding.safety,
            keptReason: nil)

        let outcome = try #require(remover(world).remove([finding], mode: .delete, dryRun: false).first)

        #expect(outcome.status == .skipped)
        #expect(outcome.reason == "rule not loaded")
        #expect(FileManager.default.fileExists(atPath: finding.path))
    }

    @Test func adminFindingsGoThroughOneHelperCallThatChecksEachItemAgain() async throws {
        let root = try TempDir()
        let home = root.path("Users/me")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let old = Date().addingTimeInterval(-30 * 86_400)
        try root.write("private/var/log/system.log.0.gz", "a", modified: old)
        try root.write("private/var/log/wifi.log.0.bz2", "b", modified: old)
        try root.write("Applications/Install macOS Tahoe.app/Contents/Info.plist")
        let logs = try RuleDecoding.decode(
            yaml: """
                id: system.logs
                name: System logs
                version: 1
                category: system
                description: Old logs.
                safety: safe
                admin: true
                find:
                  paths: ["/private/var/log/*.gz", "/private/var/log/*.bz2"]
                  older-than: 7d
                """, file: URL(fileURLWithPath: "/r/system/logs/rule.yaml"))
        let installers = try RuleDecoding.decode(
            yaml: """
                id: installers.macos
                name: macOS installers
                version: 1
                category: installers
                description: Installers.
                safety: check-first
                admin: true
                find:
                  paths: ["/Applications/Install macOS *.app"]
                """, file: URL(fileURLWithPath: "/r/installers/macos/rule.yaml"))
        let rules = [logs, installers].map {
            LoadedRule(rule: $0, source: .pack("rules"), file: URL(fileURLWithPath: "/r/\($0.id).yaml"), fixtures: [], yaml: "")
        }
        let safety = PathSafety(home: home, systemRoot: root.url)
        let matcher = Matcher(home: home, projectRoots: [], safety: safety, access: DiskAccess(home: home, fullDiskAccess: true))
        let state = FixedSystemState(workingDirectories: [], bundleIDs: [], installed: [], now: Date())
        let findings = await Scanner(rules: rules, matcher: matcher, state: state).runToEnd()
        #expect(findings.count == 3)
        // Swapped after the scan: the script must leave it.
        let wifi = root.path("private/var/log/wifi.log.0.bz2")
        try FileManager.default.removeItem(at: wifi)
        try "new".write(to: wifi, atomically: true, encoding: .utf8)
        let shell = HelperShell(root: root.url, home: home)

        let remover = Remover(
            rules: rules, matcher: matcher, state: state, safety: safety, trash: .folder(home.appendingPathComponent(".Trash")),
            lock: OperationLock(url: root.path("op.lock")), adminShell: shell)
        let outcomes = remover.remove(findings, mode: .delete, dryRun: false)

        #expect(shell.runs == 1, "one helper call, so at most one password prompt, for every admin item")
        let byName = Dictionary(uniqueKeysWithValues: outcomes.map { (URL(fileURLWithPath: $0.path).lastPathComponent, $0) })
        #expect(byName["system.log.0.gz"]?.status == .deleted)
        #expect(!FileManager.default.fileExists(atPath: root.path("private/var/log/system.log.0.gz").path))
        #expect(byName["wifi.log.0.bz2"]?.status == .skipped && FileManager.default.fileExists(atPath: wifi.path))
        #expect(byName["Install macOS Tahoe.app"]?.status == .trashed, "a Review item goes to the Trash")
        let logged = try String(contentsOf: OperationsLog(home: home).url, encoding: .utf8)
        #expect(
            logged.contains("\tClean\tdeleted\t") && logged.contains("system.log.0.gz") && !logged.contains("wifi.log"),
            "what went is logged, what stayed is not")
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent(".Trash/Install macOS Tahoe.app").path))
    }
}
