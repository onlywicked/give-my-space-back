import CleanEngine
import DiskUsage
import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanFeature

/// A fake home with one idle and one busy Next.js project, a Bun cache, and a check-first rule.

@MainActor @Suite(.serialized) struct CleanModelTests {
    @Test func scanMeasuresStorageAndRemembersIt() async throws {
        let world = try AppWorld()
        let cache = world.root.appendingPathComponent("cache/storage.json")
        let measured = StorageBreakdown(
            total: 1_000, free: 400, parts: [.init(kind: .projects, bytes: 350), .init(kind: .other, bytes: 250)], complete: true,
            measuredAt: Date(timeIntervalSince1970: 2_000))
        let model = CleanModel(config: world.config, state: world.busyState, storageCache: cache, measureStorage: { _ in measured })
        #expect(model.storage == nil, "nothing measured yet")

        await model.scan()
        await model.storageMeasurement?.value

        #expect(model.storage == measured)
        #expect(model.lastFoundBytes == model.totalBytes, "what the scan found is kept for after a clean")
        let relaunched = CleanModel(config: world.config, state: world.busyState, storageCache: cache, measureStorage: { _ in measured })
        #expect(relaunched.storage == measured, "the last breakdown shows right away next time")
    }

    @Test func openingReadsNothingBeforeTheFirstScan() async throws {
        let world = try AppWorld()
        let measured = StorageBreakdown(
            total: 1_000, free: 400, parts: [.init(kind: .library, bytes: 600)], complete: true, measuredAt: Date())
        let model = CleanModel(config: world.config, state: world.busyState, measureStorage: { _ in measured })

        model.measureStorageIfStale(now: Date())

        #expect(model.storageMeasurement == nil, "the disk is read only once the person asks for a scan")
        #expect(model.storage == nil)
    }

    @Test func openingKeepsARecentBreakdown() async throws {
        let world = try AppWorld()
        let cache = world.root.appendingPathComponent("cache/storage.json")
        let recent = StorageBreakdown(
            total: 1_000, free: 400, parts: [.init(kind: .library, bytes: 600)], complete: true,
            measuredAt: Date(timeIntervalSince1970: 10_000))
        try recent.save(to: cache)
        let model = CleanModel(config: world.config, state: world.busyState, storageCache: cache, measureStorage: { _ in recent })
        await model.scan()
        await model.storageMeasurement?.value

        model.measureStorageIfStale(now: Date(timeIntervalSince1970: 10_000 + 600))
        #expect(model.storageMeasurement == nil, "ten minutes old is fresh enough")

        model.measureStorageIfStale(now: Date(timeIntervalSince1970: 10_000 + 7_200))
        #expect(model.storageMeasurement != nil, "two hours old is measured again")
        await model.storageMeasurement?.value
    }

    @Test func scanBuildsGroupsAndPreselectsSafe() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)

        await model.scan()

        #expect(model.phase == .results)
        #expect(Set(model.groups.map(\.id)) == ["dev.nextjs.build-output", "caches.bun.install-cache", "dev.android.avds"])
        let avd = try #require(model.groups.first { $0.id == "dev.android.avds" })
        let next = try #require(model.groups.first { $0.id == "dev.nextjs.build-output" })
        #expect(avd.safety == .checkFirst)
        #expect(!model.isSelected(avd))
        #expect(model.isSelected(next))
        let bun = try #require(model.groups.first { $0.id == "caches.bun.install-cache" })
        #expect(model.selectedBytes == next.bytes + bun.bytes)
        #expect(model.groups.first?.bytes == model.groups.map(\.bytes).max(), "largest group first")
    }

    @Test func keptFindingsAreListedNotSelectable() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)

        await model.scan()

        #expect(model.kept.map(\.path).contains { $0.hasSuffix("code/busy/.next") })
        let next = try #require(model.groups.first { $0.id == "dev.nextjs.build-output" })
        #expect(next.findings.count == 1, "the busy project is not in the group")
    }

    @Test func deselectedFindingIsNeverRemoved() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        await model.scan()
        let bun = try #require(model.groups.first { $0.id == "caches.bun.install-cache" })

        model.toggle(bun)
        await model.remove(mode: .delete)

        #expect(world.exists(".bun/install/cache"))
        #expect(!world.exists("code/idle/.next"))
        #expect(world.exists(".android/avd/Pixel.avd"), "check-first group was never selected")
    }

    @Test func removeReportsMovedAndSkipped() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        await model.scan()
        // The idle project's folder disappears before removal.
        try FileManager.default.removeItem(at: world.root.appendingPathComponent("code/idle/.next"))

        await model.remove(mode: .delete)

        guard case .done(let summary) = model.phase else {
            Issue.record("expected done, got \(model.phase)")
            return
        }
        #expect(summary.removedCount == 1)
        #expect(summary.skipped.count == 1)
        #expect(summary.skipped.first?.reason == "missing")
        #expect(summary.mode == .delete)
        #expect(summary.bytesFreedNow > 0)
    }

    @Test func trashModeReportsSpaceAfterEmptying() async throws {
        let world = try AppWorld()
        let model = CleanModel(
            config: world.config, state: world.busyState, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        await model.scan()

        await model.remove(mode: .trash)

        guard case .done(let summary) = model.phase else {
            Issue.record("expected done")
            return
        }
        #expect(summary.mode == .trash)
        #expect(summary.bytesFreedNow == 0)
        #expect(summary.bytesInTrash > 0)
        for url in summary.trashURLs { try? FileManager.default.removeItem(atPath: url) }
    }

    @Test func safeItemsAreDeletedAndReviewItemsGoToTheTrash() async throws {
        let world = try AppWorld()
        let model = CleanModel(
            config: world.config, state: world.busyState, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        await model.scan()
        let avd = try #require(model.groups.first { $0.id == "dev.android.avds" })
        model.toggle(avd)

        await model.remove(mode: .delete)

        guard case .done(let summary) = model.phase else {
            Issue.record("expected done, got \(model.phase)")
            return
        }
        #expect(!world.exists("code/idle/.next"))
        #expect(!world.exists(".android/avd/Pixel.avd"))
        #expect(summary.trashURLs.count == 1, "only the review item went to the Trash")
        #expect(summary.trashURLs.first?.hasSuffix("Pixel.avd") == true)
        #expect(summary.bytesInTrash == avd.bytes)
        #expect(summary.bytesFreedNow > 0, "the safe items were deleted")
        for url in summary.trashURLs { try? FileManager.default.removeItem(atPath: url) }
    }

    @Test func finishingShowsWhatIsLeftOrTheDisk() async throws {
        let world = try AppWorld()
        let model = CleanModel(
            config: world.config, state: world.busyState, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        await model.scan()

        await model.remove(mode: .delete)
        model.finish()
        #expect(model.phase == .results, "the unselected review item is still there")

        model.selectAll()
        await model.remove(mode: .delete)
        model.finish()
        #expect(model.phase == .ready, "nothing left: back to the disk")
        #expect(model.lastScan != nil)
    }

    @Test func secondScanReplacesFirst() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)

        await model.scan()
        let first = model.groups.map(\.findings.count)
        await model.scan()

        #expect(model.groups.map(\.findings.count) == first)
    }

    @Test func emptyScanGoesToResultsWithNothingFound() async throws {
        let world = try AppWorld()
        for path in ["code", ".bun", ".android"] {
            try FileManager.default.removeItem(at: world.root.appendingPathComponent(path))
        }
        let model = CleanModel(config: world.config, state: world.busyState)

        await model.scan()

        #expect(model.phase == .results)
        #expect(model.groups.isEmpty)
        #expect(model.selectedBytes == 0)
    }

    @Test func scanProgressMarksEveryRuleDone() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)

        await model.scan()

        #expect(model.steps.count == 3)
        #expect(model.steps.allSatisfy { $0.state == .done })
        #expect(model.lastScan != nil)
    }

    private func holdLock(home: URL, as name: String) throws -> Process {
        let lock = OperationLock(home: home).url
        try FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        holder.arguments = [
            "-e",
            "use Fcntl qw(:flock); open(my $f, '>', $ARGV[0]) or die; flock($f, LOCK_EX) or die; print $f '\(name)'; $f->flush; sleep 5",
            lock.path,
        ]
        try holder.run()
        return holder
    }

    @Test func doneSaysWhyItemsWereSkipped() async throws {
        let world = try AppWorld()
        let model = CleanModel(
            config: world.config, state: world.busyState, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        await model.scan()
        let holder = try holdLock(home: world.root, as: "Apps")
        defer { holder.terminate() }
        try await Task.sleep(for: .milliseconds(600))

        await model.remove(mode: .trash)

        guard case .done(let summary) = model.phase else {
            Issue.record("expected done")
            return
        }
        #expect(summary.removedCount == 0)
        #expect(summary.skipReasons.first?.reason == "another cleanup is running (Apps)")
        #expect(summary.skipReasons.first?.count == summary.skipped.count)
    }

    @Test func anUnreadableListStopsRemovalAndSaysSoOnResults() async throws {
        let world = try AppWorld()
        let model = CleanModel(
            config: world.config, state: world.busyState, trash: .folder(world.root.appendingPathComponent(".test-trash")))
        await model.scan()
        try AppWorld.write(world.root, "protected.json", "{")

        await model.remove(mode: .trash)

        #expect(model.phase == .results)
        #expect(model.problem?.contains("Never Clean") == true)
    }

    @Test func freeNowWaitsForOtherCleanups() async throws {
        let world = try AppWorld()
        let inTrash = try TempDir()
        let item = try inTrash.write("node_modules/x")
        let model = CleanModel(config: world.config, state: world.busyState)
        let holder = try holdLock(home: world.root, as: "Apps")
        defer { holder.terminate() }
        try await Task.sleep(for: .milliseconds(600))

        let refusal = await model.freeNow([item.deletingLastPathComponent().path])

        #expect(refusal?.contains("another cleanup is running (Apps)") == true)
        #expect(FileManager.default.fileExists(atPath: item.path))
    }
}

@MainActor @Suite struct ManageSeparatelyTests {
    @Test func manualItemsAreListedApartWithTheirCommandAndNeverSelected() async throws {
        let world = try AppWorld()
        try AppWorld.write(world.root, ".docker-data/disk.raw", String(repeating: "d", count: 40_000))
        try AppWorld.write(
            world.root, "rules/developer/docker-disk-image/rule.yaml",
            """
            id: caches.docker.disk-image
            name: Docker disk image
            version: 1
            category: developer
            description: Docker's images and volumes.
            safety: manual
            manage: docker system prune
            find:
              paths: [~/.docker-data]
            """)
        let model = CleanModel(config: world.config, state: world.busyState)

        await model.scan()
        model.selectAll()

        let docker = try #require(model.managed.first as ManagedItem?)
        #expect(docker.name == "Docker disk image")
        #expect(docker.manage == "docker system prune")
        #expect(docker.bytes > 0)
        #expect(!model.kept.contains { $0.ruleID == "caches.docker.disk-image" }, "not counted as kept to protect your work")
        #expect(!model.groups.contains { $0.id == "caches.docker.disk-image" })
        #expect(!model.selected.contains { $0.contains("docker") })
    }
}

@MainActor @Suite struct CleanSectionsTests {
    @Test func cleanCoversEverySectionButAITools() throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        #expect(model.categories == Set(RuleCategory.allCases).subtracting([.aiTools]))
        #expect(model.categories.contains(.trash) && model.categories.contains(.system) && model.categories.contains(.logs))
    }
}

@MainActor @Suite struct ResultsBoardTests {
    @Test func groupsSayWhereTheyAreAndWhatIsCheckedBeforeTheyMove() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        await model.scan()

        let bun = try #require(model.groups.first { $0.id == "caches.bun.install-cache" })
        #expect(bun.location == "~/.bun/install/cache")
        #expect(bun.checks == ["Same folder as at the scan", "Not on your Never Clean list"])
        let next = try #require(model.groups.first { $0.id == "dev.nextjs.build-output" })
        #expect(next.checks.first == "No program is working in the project")
        #expect(bun.detail == "~/.bun/install/cache", "one item: where it is")
        #expect(next.detail == "1 project", "a folder in projects: how many")
        let avd = try #require(model.groups.first { $0.id == "dev.android.avds" })
        #expect(avd.detail == "~/.android/avd/Pixel.avd")
    }

    @Test func tierTotalsMatchTheirItems() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        await model.scan()

        #expect(model.safeBytes == model.groups.filter { $0.safety == .safe }.reduce(0) { $0 + $1.bytes })
        #expect(model.reviewBytes == model.groups.filter { $0.safety == .checkFirst }.reduce(0) { $0 + $1.bytes })
        #expect(model.keptCount == model.kept.count)
    }

    @Test func neverCleanThisProtectsTheRuleAndHidesIt() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        await model.scan()
        let bun = try #require(model.groups.first { $0.id == "caches.bun.install-cache" })

        try model.neverClean(bun)

        #expect(!model.groups.contains { $0.id == bun.id })
        #expect(try world.config.protectedItems().protects(path: "/anything", ruleID: bun.id))
    }

    @Test func aRuleThatNeedsAnAgeIsOfferedAndRunsOnceOneIsChosen() async throws {
        let world = try AppWorld()
        try AppWorld.write(
            world.root, "rules/ai-tools/test-old-chats/rule.yaml",
            """
            id: ai.test.old-chats
            name: Old Test chats
            version: 1
            category: ai-tools
            description: Saved chats. They cannot be rebuilt.
            safety: check-first
            enabled: false
            find:
              paths: [~/.test/chats/*.jsonl]
              older-than: 90d
            """)
        try AppWorld.write(world.root, ".test/chats/a.jsonl", "{}")
        let old = Date().addingTimeInterval(-45 * 86_400)
        try FileManager.default.setAttributes(
            [.modificationDate: old], ofItemAtPath: world.root.appendingPathComponent(".test/chats/a.jsonl").path)
        let model = CleanModel(config: world.config, categories: [.aiTools], state: world.busyState, ollama: { nil })

        #expect(model.ageChoices.map(\.id) == ["ai.test.old-chats"], "off until the person picks an age")

        await model.chooseAge(for: "ai.test.old-chats", days: 30)

        #expect(model.ageChoices.isEmpty)
        #expect(model.groups.contains { $0.id == "ai.test.old-chats" }, "a 45-day-old chat is listed at 30 days")
    }
}
