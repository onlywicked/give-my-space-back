import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

@Suite(.serialized) struct RemoverIdentityTests {
    private func idleFinding(_ world: World) async throws -> Finding {
        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state(busy: true)).runToEnd()
        return try #require(findings.first { $0.path.hasSuffix("code/idle/.next") })
    }

    private func remove(_ finding: Finding, in world: World) throws -> RemovalOutcome {
        let remover = Remover(
            rules: world.rules, matcher: world.matcher, state: world.state(busy: true), safety: PathSafety(home: world.home.url),
            trash: .folder(world.home.path(".test-trash")))
        return try #require(remover.remove([finding], mode: .trash, dryRun: false).first)
    }

    @Test func scanRecordsIdentity() async throws {
        let world = try World()
        let finding = try await idleFinding(world)
        #expect(finding.identity == FileIdentity(of: URL(fileURLWithPath: finding.path)))
        #expect(finding.identity != nil)
    }

    @Test func replacedFolderIsSkipped() async throws {
        let world = try World()
        let finding = try await idleFinding(world)
        try FileManager.default.removeItem(atPath: finding.path)
        try world.home.write("code/idle/.next/new-build", "rebuilt")

        let outcome = try remove(finding, in: world)

        #expect(outcome.status == .skipped)
        #expect(outcome.reason == "changed since the scan; scan again")
        #expect(FileManager.default.fileExists(atPath: finding.path + "/new-build"))
    }

    @Test func symlinkSwapIsSkipped() async throws {
        let world = try World()
        let finding = try await idleFinding(world)
        let precious = try world.home.write("Documents/precious/.next/keep", "mine")
        try FileManager.default.removeItem(atPath: finding.path)
        try FileManager.default.createSymbolicLink(atPath: finding.path, withDestinationPath: precious.deletingLastPathComponent().path)

        let outcome = try remove(finding, in: world)

        #expect(outcome.status == .skipped)
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }

    @Test func findingWithoutIdentityAsksForAScan() async throws {
        let world = try World()
        let scanned = try await idleFinding(world)
        let old = Finding(
            ruleID: scanned.ruleID, source: scanned.source, path: scanned.path, bytes: scanned.bytes, safety: scanned.safety,
            keptReason: nil)

        let outcome = try remove(old, in: world)

        #expect(outcome.status == .skipped)
        #expect(outcome.reason == "scan again before removing")
        #expect(FileManager.default.fileExists(atPath: scanned.path))
    }

    @Test func unchangedFolderIsRemoved() async throws {
        let world = try World()
        let finding = try await idleFinding(world)

        let outcome = try remove(finding, in: world)

        #expect(outcome.status == .trashed)
        #expect(!FileManager.default.fileExists(atPath: finding.path))
    }

    @Test func swapDuringTheMoveToTrashIsPutBack() async throws {
        let world = try World()
        let finding = try await idleFinding(world)
        let bin = world.home.path(".test-trash")
        // A trash that swaps the folder for another one at the last moment, the race the identity check must catch.
        let swapping = Trash { url in
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("someone else's".utf8).write(to: url.appendingPathComponent("other"))
            return try Trash.folder(bin).move(url)
        }
        let remover = Remover(
            rules: world.rules, matcher: world.matcher, state: world.state(busy: true), safety: PathSafety(home: world.home.url),
            trash: swapping)

        let outcome = try #require(remover.remove([finding], mode: .trash, dryRun: false).first)

        #expect(outcome.status == .skipped)
        #expect(outcome.reason == "changed since the scan; scan again")
        #expect(FileManager.default.fileExists(atPath: finding.path + "/other"), "the other folder is put back")
    }

    @Test func claimRefusesAnItemThatIsNotTheScannedOne() throws {
        let home = try TempDir()
        let scanned = try home.mkdir("a/.next")
        let identity = try #require(FileIdentity(of: scanned))
        try FileManager.default.removeItem(at: scanned)
        try home.write("a/.next/new", "new")

        #expect(Remover.claim(scanned, expecting: identity) == nil)
        #expect(FileManager.default.fileExists(atPath: scanned.appendingPathComponent("new").path))

        let fresh = try #require(FileIdentity(of: scanned))
        let claimed = try #require(Remover.claim(scanned, expecting: fresh))
        #expect(!FileManager.default.fileExists(atPath: scanned.path))
        #expect(FileManager.default.fileExists(atPath: claimed.appendingPathComponent("new").path))
    }

    @Test func idChangesWhenTheItemIsReplaced() {
        let first = Finding(
            ruleID: "r", source: "s", path: "/x/.next", bytes: 1, safety: .safe, keptReason: nil,
            identity: FileIdentity(device: 1, inode: 2))
        let replaced = Finding(
            ruleID: "r", source: "s", path: "/x/.next", bytes: 1, safety: .safe, keptReason: nil,
            identity: FileIdentity(device: 1, inode: 3))
        #expect(first.id != replaced.id)
    }
}
