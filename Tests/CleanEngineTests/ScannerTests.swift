import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

@Suite struct ScannerTests {
    @Test func scanStreamsPerRuleEvents() async throws {
        let world = try World()
        var events: [String] = []
        for await event in Scanner(rules: world.rules, matcher: world.matcher, state: world.state()).run() {
            switch event {
            case .ruleStarted(let id): events.append("start \(id)")
            case .finding(let finding): events.append("finding \(finding.ruleID)")
            case .ruleFinished(let id, _): events.append("finish \(id)")
            case .warning: break
            }
        }
        for id in ["dev.nextjs.build-output", "caches.bun.install-cache"] {
            let mine = events.filter { $0.hasSuffix(id) }
            #expect(mine.first == "start \(id)")
            #expect(mine.last == "finish \(id)")
            #expect(mine.contains("finding \(id)"))
        }
    }

    @Test func keptFindingsCarryReason() async throws {
        let world = try World()
        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state()).runToEnd()

        let busy = try #require(findings.first { $0.path.hasSuffix("code/busy/.next") })
        let idle = try #require(findings.first { $0.path.hasSuffix("code/idle/.next") })
        #expect(busy.keptReason == .inUse)
        #expect(idle.keptReason == nil)
        #expect(idle.bytes >= 50_000)
        #expect(idle.source == "Built-in")
        #expect(idle.safety == .safe)
    }

    @Test func emptyFoldersAreNotReported() async throws {
        let world = try World()
        try world.home.write("code/empty/next.config.mjs")
        try world.home.mkdir("code/empty/.next")

        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state()).runToEnd()

        #expect(!findings.contains { $0.path.hasSuffix("code/empty/.next") })
    }

    @Test func findingIdIsStable() {
        let a = Finding.makeID(ruleID: "dev.x", path: "/a/b")
        #expect(a == Finding.makeID(ruleID: "dev.x", path: "/a/b"))
        #expect(a != Finding.makeID(ruleID: "dev.x", path: "/a/c"))
        #expect(a.count == 12)
    }

    @Test func cacheRoundTrip() async throws {
        let world = try World()
        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state()).runToEnd()
        let file = world.home.path("cache/last-scan.json")

        try ScanCache.save(findings, to: file)

        #expect(try ScanCache.load(from: file) == findings)
    }

    @Test func settingsRoundTripsProjectRoots() throws {
        let home = try TempDir()
        let url = home.path("settings.json")
        try Settings(removalMode: .delete, projectRoots: ["~/work", "~/oss"]).save(to: url)

        let loaded = Settings.load(from: url)

        #expect(loaded.projectRoots == ["~/work", "~/oss"])
        #expect(loaded.removalMode == .delete)
        try home.write("old.json", #"{"removalMode":"trash"}"#)
        #expect(Settings.load(from: home.path("old.json")).projectRoots == nil)
    }

    @Test func settingsDeleteSafeItemsByDefault() throws {
        let home = try TempDir()
        #expect(Settings.load(from: home.path("missing.json")).removalMode == .delete)
        try home.write("bad.json", "{ nope")
        #expect(Settings.load(from: home.path("bad.json")).removalMode == .delete)
        try home.write("trash.json", #"{"removalMode":"trash"}"#)
        #expect(Settings.load(from: home.path("trash.json")).removalMode == .trash)
    }
}

@Suite struct ManualTierTests {
    private let manualRule = """
        id: storage.docker.disk-image
        name: Docker disk image
        version: 1
        category: caches
        description: Docker's images, containers and volumes.
        safety: manual
        manage: docker system prune
        find:
          paths: [~/.docker-data]
        """

    @Test func manualFindingsAreShownButNeverRemoved() async throws {
        let world = try World(extraRules: [manualRule])
        try world.home.write(".docker-data/disk.raw", String(repeating: "d", count: 40_000))
        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state(busy: false)).runToEnd()
        let docker = try #require(findings.first { $0.ruleID == "storage.docker.disk-image" })

        #expect(docker.keptReason == .manual)
        #expect(docker.bytes > 0)

        let remover = Remover(
            rules: world.rules, matcher: world.matcher, state: world.state(busy: false), safety: PathSafety(home: world.home.url),
            trash: .folder(world.home.path(".test-trash")), protected: ProtectedItems(entries: [], home: world.home.url))
        let forced = Finding(
            ruleID: docker.ruleID, source: docker.source, path: docker.path, bytes: docker.bytes, safety: docker.safety,
            keptReason: nil, identity: docker.identity)
        let outcome = try #require(remover.remove([forced], mode: .delete, dryRun: false).first)

        #expect(outcome.status == .skipped)
        #expect(FileManager.default.fileExists(atPath: docker.path))
    }
}

@Suite struct TrashItemsTests {
    @Test func anItemAlreadyInTheTrashIsDeletedEvenInTrashMode() async throws {
        let rule = """
            id: maintenance.trash
            name: Trash
            version: 1
            category: maintenance
            description: Everything in the Trash.
            safety: check-first
            find:
              paths: [~/.Trash/*]
            """
        let world = try World(extraRules: [rule])
        try world.home.write(".Trash/old.dmg", String(repeating: "t", count: 40_000))
        let access = DiskAccess(home: world.home.url, fullDiskAccess: true)
        let matcher = Matcher(home: world.home.url, projectRoots: [], safety: PathSafety(home: world.home.url), access: access)
        let findings = await Scanner(rules: world.rules, matcher: matcher, state: world.state(busy: false)).runToEnd()
        let old = try #require(findings.first { $0.ruleID == "maintenance.trash" })
        let testTrash = world.home.path(".test-trash")
        let remover = Remover(
            rules: world.rules, matcher: matcher, state: world.state(busy: false), safety: PathSafety(home: world.home.url),
            trash: .folder(testTrash), protected: ProtectedItems(entries: [], home: world.home.url))

        let outcome = try #require(remover.remove([old], mode: .trash, dryRun: false).first)

        #expect(outcome.status == .deleted)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect((try? FileManager.default.contentsOfDirectory(atPath: testTrash.path))?.isEmpty ?? true)
    }

    @Test func anItemInICloudDrivesTrashIsDeletedAndNothingElseInICloudDriveIsFound() async throws {
        let rule = """
            id: maintenance.icloud-drive-trash
            name: iCloud Drive's Trash
            version: 1
            category: trash
            description: Files deleted from iCloud Drive.
            safety: check-first
            find:
              paths: ["~/Library/Mobile Documents/.Trash/*", "~/Library/Mobile Documents/com~apple~CloudDocs/*"]
            """
        let world = try World(extraRules: [rule])
        try world.home.write("Library/Mobile Documents/.Trash/old.pages", String(repeating: "t", count: 40_000))
        try world.home.write("Library/Mobile Documents/com~apple~CloudDocs/keep.pages", "k")
        let access = DiskAccess(home: world.home.url, fullDiskAccess: true)
        let matcher = Matcher(home: world.home.url, projectRoots: [], safety: PathSafety(home: world.home.url), access: access)
        let findings = await Scanner(rules: world.rules, matcher: matcher, state: world.state(busy: false)).runToEnd()
            .filter { $0.ruleID == "maintenance.icloud-drive-trash" }
        #expect(findings.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["old.pages"], "the rest of iCloud Drive is never read")
        let testTrash = world.home.path(".test-trash")
        let remover = Remover(
            rules: world.rules, matcher: matcher, state: world.state(busy: false), safety: PathSafety(home: world.home.url),
            trash: .folder(testTrash), protected: ProtectedItems(entries: [], home: world.home.url))

        let outcome = try #require(remover.remove(findings, mode: .trash, dryRun: false).first)

        #expect(outcome.status == .deleted, "already deleted from iCloud Drive, so the Trash would free nothing")
        #expect((try? FileManager.default.contentsOfDirectory(atPath: testTrash.path))?.isEmpty ?? true)
    }

    @Test func aLiveLogIsEmptiedWhereItIsNotMoved() async throws {
        let rule = """
            id: logs.large-live-logs
            name: Large logs
            version: 1
            category: logs
            description: Logs still being written.
            safety: check-first
            empty-in-place: true
            find:
              paths: ["~/Library/Logs/*.log"]
              larger-than: 1MB
            """
        let world = try World(extraRules: [rule])
        try world.home.write("Library/Logs/app.log", String(repeating: "l", count: 3_000_000))
        try world.home.write("Library/Logs/small.log", "s")
        let access = DiskAccess(home: world.home.url, fullDiskAccess: true)
        let matcher = Matcher(home: world.home.url, projectRoots: [], safety: PathSafety(home: world.home.url), access: access)
        let findings = await Scanner(rules: world.rules, matcher: matcher, state: world.state(busy: false)).runToEnd()
            .filter { $0.ruleID == "logs.large-live-logs" }
        #expect(findings.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["app.log"])
        let testTrash = world.home.path(".test-trash")
        let remover = Remover(
            rules: world.rules, matcher: matcher, state: world.state(busy: false), safety: PathSafety(home: world.home.url),
            trash: .folder(testTrash), protected: ProtectedItems(entries: [], home: world.home.url))

        let outcome = try #require(remover.remove(findings, mode: .trash, dryRun: false).first)

        let log = world.home.path("Library/Logs/app.log")
        #expect(outcome.status == .emptied)
        #expect(outcome.bytesFreedNow >= 3_000_000)
        #expect((try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) == 0, "still there, empty")
        #expect((try? FileManager.default.contentsOfDirectory(atPath: testTrash.path))?.isEmpty ?? true, "nothing went to the Trash")
    }
}
