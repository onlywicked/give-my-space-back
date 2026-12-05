import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

/// Every scan in Apps can be stopped: the screen goes back to how it was, and a stopped check says so.
@MainActor @Suite struct AppsStopTests {
    @Test func stoppingTheUpdateCheckEndsItsDownloadsAndSaysItStopped() async throws {
        let root = try TempDir()
        try root.mkdir("Applications/Slow.app/Contents")
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.slow", "CFBundleShortVersionString": "1.0", "SUFeedURL": "https://example.com/feed.xml",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("Applications/Slow.app/Contents/Info.plist"))
        let source = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil },
            fetch: { _ in
                // A feed that never answers, except to being cancelled.
                try? await Task.sleep(for: .seconds(30))
                return nil
            })
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let model = AppUpdatesModel(source: source, defaults: defaults, running: { [] })

        let loading = Task { await model.load() }
        for _ in 0..<2000 where !model.isLoading { try await Task.sleep(for: .milliseconds(1)) }
        // Timed from Stop: how long the check took to start depends on how busy the Mac is.
        let started = Date()
        model.stop()
        #expect(!model.isLoading && model.stopped && !model.hasLoaded)
        await loading.value
        #expect(Date().timeIntervalSince(started) < 10, "the feed download was cancelled, not waited for its 30 seconds")
        #expect(model.updates.isEmpty)
    }

    @Test func stoppingTheToolListSaysItStoppedAndTheNextLoadStartsFresh() async throws {
        let home = try TempDir()
        // Homebrew answers only once the test lets it, so Stop always comes while the listing runs.
        let answer = DispatchSemaphore(value: 0)
        let blocked = LockedArray<Bool>([false])
        let source = CommandLineTools(
            home: home.url, lock: OperationLock(url: home.path("op.lock")), locate: { $0 == "brew" ? "/b/brew" : nil },
            run: { _ in
                if !blocked.values[0] {
                    blocked.set(0, true)
                    answer.wait()
                }
                return (0, "")
            })
        let model = CommandLineToolsModel(source: source)

        let loading = Task { await model.load() }
        for _ in 0..<5000 where !model.isLoading { try await Task.sleep(for: .milliseconds(1)) }
        model.stop()
        #expect(!model.isLoading && model.stopped && !model.hasLoaded)
        answer.signal()
        await loading.value
        #expect(!model.hasLoaded, "what a stopped list found later is not shown")

        await model.load()
        #expect(model.hasLoaded && !model.stopped)
    }

    @Test func stoppingTheAppScanGoesBackToTheStartAndChecksNoMoreApps() async throws {
        let root = try TempDir()
        for index in 0..<40 {
            let plist: [String: Any] = ["CFBundleIdentifier": "com.example.app\(index)", "CFBundleExecutable": "bin"]
            try root.mkdir("Applications/App\(index).app/Contents/MacOS")
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: root.path("Applications/App\(index).app/Contents/Info.plist"))
        }
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")))
        // The scan starts only once the test lets it, so Stop always comes while it runs.
        let go = DispatchSemaphore(value: 0)
        let model = AppsModel(
            inventory: inventory, startup: StartupItems(home: root.path("home"), trash: .folder(root.path("Trash")), systemFolders: []),
            state: {
                go.wait()
                return FixedSystemState()
            })

        let loading = Task { await model.load() }
        for _ in 0..<5000 where !model.isLoading { try await Task.sleep(for: .milliseconds(1)) }
        model.stop()
        #expect(!model.isLoading && !model.hasLoaded && model.foundSoFar.isEmpty)
        go.signal()
        await loading.value
        #expect(model.apps.isEmpty && !model.hasLoaded, "a stopped scan's apps are not shown")
    }
}
