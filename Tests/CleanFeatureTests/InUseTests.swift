import DiskUsage
import Foundation
import Platform
import TestSupport
import Testing

@testable import CleanFeature

@MainActor @Suite(.serialized) struct InUseTests {
    /// Finder is always running, so a cache kept while Finder runs is listed as in use, with Finder named.
    @Test func aCacheKeptWhileItsAppRunsIsListedWithTheApp() async throws {
        let world = try AppWorld()
        try AppWorld.write(
            world.root, "rules/app-caches/finder-cache/rule.yaml",
            """
            id: caches.finder.cache
            name: Finder cache
            version: 1
            category: app-caches
            description: Files Finder kept.
            safety: safe
            find:
              paths: ["~/Library/Caches/com.apple.finder"]
            keep-if:
              - app-running: com.apple.finder
            """)
        try AppWorld.write(world.root, "Library/Caches/com.apple.finder/a", String(repeating: "f", count: 40_000))
        let model = CleanModel(
            config: world.config, state: { FixedSystemState(bundleIDs: ["com.apple.finder"]) },
            measureStorage: { _ in StorageBreakdown(total: 1, free: 1, parts: [], complete: true, measuredAt: Date()) })

        await model.scan()

        let item = try #require(model.inUse.first { $0.id == "caches.finder.cache" })
        #expect(item.appName == "Finder")
        #expect(item.appIDs == ["com.apple.finder"])
        #expect(item.bytes > 0)
        #expect(!model.groups.contains { $0.id == "caches.finder.cache" }, "never offered while in use")
    }
}
