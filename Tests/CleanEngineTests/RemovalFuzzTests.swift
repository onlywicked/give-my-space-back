import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

/// Removal given findings no scan made: random paths, paths that climb out with `..`, links out of the home, and the
/// identity of whatever is really there. Only what a rule finds right now is ever removed, and nothing outside the home.
@Suite(.serialized) struct RemovalFuzzTests {
    /// The temporary folder is reached as both /var and /private/var; one spelling for both.
    private func plain(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path }

    /// Every file under `root`, by path.
    private func files(under root: URL) -> Set<String> {
        let paths = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        return Set(paths.map { plain(root.appendingPathComponent($0).standardizedFileURL.path) })
    }

    @Test func forgedFindingsRemoveOnlyWhatARuleFindsNow() async throws {
        var fuzz = Fuzz(seed: 23)
        var removedSome = false
        for _ in 0..<max(3, Fuzz.rounds / 30) {
            let world = try World()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", "p")
            try FileManager.default.createSymbolicLink(at: world.home.path("code/out"), withDestinationURL: outside.path("keep"))
            try world.home.write("Documents/thesis.txt", "t")
            let real = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state(busy: false)).runToEnd()
            let targets = [
                world.home.path("Documents/thesis.txt").path, world.home.path("code/out").path, outside.path("keep").path,
                world.home.path("code/idle").path, world.home.path("code/idle/.next/../next.config.mjs").path, world.home.url.path,
                world.home.path(".bun/install/cache/../..").path,
            ]
            var forged: [Finding] = []
            for _ in 0..<12 {
                let path = fuzz.bool() ? fuzz.pick(targets) : fuzz.path(under: world.home.url.path)
                let rule = fuzz.pick(world.rules).rule
                forged.append(
                    Finding(
                        ruleID: fuzz.bool() ? rule.id : fuzz.string(maxPieces: 3), source: "Built-in", path: path,
                        bytes: Int64(fuzz.int(0..<9_999)),
                        safety: rule.safety, keptReason: nil, identity: FileIdentity(of: URL(fileURLWithPath: path))))
            }
            let allowed = Set(real.filter { $0.keptReason == nil }.map { plain($0.path) })
            let before = files(under: world.home.url)
            let remover = Remover(
                rules: world.rules, matcher: world.matcher, state: world.state(busy: false), safety: PathSafety(home: world.home.url),
                trash: .folder(world.home.path(".test-trash")), lock: OperationLock(url: world.home.path(".test-operation.lock")))
            _ = remover.remove(
                forged.shuffled(using: &fuzz) + (fuzz.bool() ? real : []), mode: fuzz.bool() ? .delete : .trash, dryRun: false)

            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
            let gone = before.subtracting(files(under: world.home.url))
            removedSome = removedSome || !gone.isEmpty
            for path in gone {
                #expect(allowed.contains { path == $0 || path.hasPrefix($0 + "/") }, "\(path) went, and no rule finds it")
            }
        }
        #expect(removedSome, "real findings were removed in some rounds, so the checks above were tested")
    }

    @Test func overlappingFindingsAreNeverCountedTwice() {
        var fuzz = Fuzz(seed: 29)
        let parts = ["a", "b", "c", "a b", "é", ".next"]
        for _ in 0..<Fuzz.rounds * 5 {
            let findings = (0..<fuzz.int(0..<12)).map { _ in
                let path = "/h/" + (0..<fuzz.int(1..<4)).map { _ in fuzz.pick(parts) }.joined(separator: "/")
                return Finding(
                    ruleID: fuzz.pick(["general", "specific1", "specific2"]), source: "Built-in", path: path,
                    bytes: Int64(fuzz.int(1..<100)),
                    safety: .safe, keptReason: fuzz.int(0..<4) == 0 ? .inUse : nil)
            }
            let kept = Finding.withoutOverlaps(findings, general: ["general"])
            #expect(Set(kept.map(\.path)).count == kept.count, "a path counted twice")
            let removed = kept.filter { $0.keptReason == nil }.map(\.path)
            for finding in kept {
                #expect(!removed.contains { finding.path.hasPrefix($0 + "/") }, "\(finding.path) is inside another item that goes")
            }
            let specific = findings.filter { $0.ruleID != "general" }.map(\.path)
            for finding in kept where finding.ruleID == "general" {
                #expect(!specific.contains { $0 == finding.path || $0.hasPrefix(finding.path + "/") || finding.path.hasPrefix($0 + "/") })
            }
            #expect(kept.allSatisfy { found in findings.contains { $0.id == found.id } })
        }
    }

    @Test func aBrokenNeverCleanListIsReadOrRefusedWithoutCrashing() throws {
        var fuzz = Fuzz(seed: 31)
        let dir = try TempDir()
        let url = dir.path("protected.json")
        try ProtectedItems(entries: [.rule("caches.bun.install-cache"), .path(dir.path("keep").path)], home: dir.url).save(to: url)
        let valid = try String(contentsOf: url, encoding: .utf8)
        for _ in 0..<Fuzz.rounds * 3 {
            try (fuzz.bool() ? fuzz.mutate(valid) : fuzz.string()).write(to: url, atomically: true, encoding: .utf8)
            if let items = try? ProtectedItems.load(from: url, home: dir.url) {
                _ = items.protects(path: fuzz.path(under: dir.url.path), ruleID: fuzz.string(maxPieces: 2))
            }
        }
    }
}
