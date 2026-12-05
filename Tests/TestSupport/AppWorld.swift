package import CleanEngine
package import Foundation
package import Platform

/// A fake home folder with three rules and matching items, shared by the feature tests.
package final class AppWorld {
    package let root: URL
    package let config: EngineConfig

    package init() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("gmsb-app-\(UUID().uuidString)")
        self.root = root
        func write(_ relative: String, _ text: String = "x") throws { try Self.write(root, relative, text) }
        try write("code/idle/next.config.mjs")
        try write("code/idle/.next/a.bin", String(repeating: "a", count: 40_000))
        try write("code/busy/next.config.mjs")
        try write("code/busy/.next/b.bin", String(repeating: "b", count: 20_000))
        try write(".bun/install/cache/x.js", String(repeating: "c", count: 30_000))
        try write(".android/avd/Pixel.avd/disk.img", String(repeating: "d", count: 60_000))
        try write(
            "rules/developer/nextjs-build-output/rule.yaml",
            """
            id: dev.nextjs.build-output
            name: Next.js build output
            version: 1
            category: developer
            description: Next.js build output.
            safety: safe
            rebuild: next build
            find:
              directory: .next
              next-to-any: [next.config.mjs]
            keep-if:
              - in-use
            """)
        try write(
            "rules/app-caches/bun-install-cache/rule.yaml",
            """
            id: caches.bun.install-cache
            name: Bun install cache
            version: 1
            category: app-caches
            description: Bun downloads these again.
            safety: safe
            find:
              paths: [~/.bun/install/cache]
            """)
        try write(
            "rules/developer/android-avds/rule.yaml",
            """
            id: dev.android.avds
            name: Android emulators
            version: 1
            category: developer
            description: Virtual devices.
            safety: check-first
            find:
              paths: [~/.android/avd/*.avd]
            """)
        config = EngineConfig(
            home: root, packs: root.appendingPathComponent("rules"), custom: nil,
            projectRoots: [root.appendingPathComponent("code")],
            settingsURL: root.appendingPathComponent("settings.json"),
            cacheURL: root.appendingPathComponent("cache/last-scan.json")
        )
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    package static func write(_ root: URL, _ relative: String, _ text: String) throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    package var busyState: @Sendable () -> any SystemState {
        let busy = root.appendingPathComponent("code/busy")
        return { FixedSystemState(workingDirectories: [busy]) }
    }

    package func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
    }
}
