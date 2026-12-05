import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

/// Random sequences of everything a person can do in Apps, in a fake home with fake apps: find them, stop, tick,
/// uninstall, clear data, empty from the Trash, switch sections, search and sort, and remove or turn off startup items.
/// Nothing crashes, launchctl and Homebrew are only ever fakes, and nothing outside the fake home is touched.
@MainActor @Suite struct AppsMonkeyTests {
    private func makeApp(_ root: TempDir, _ name: String, id: String) throws {
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleShortVersionString": "1.0"]
        try root.mkdir("Applications/\(name).app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/\(name).app/Contents/Info.plist"))
        try root.write("Applications/\(name).app/Contents/MacOS/bin", String(repeating: "b", count: 3_000))
    }

    /// Six fake apps with caches, a leftover that links out of the home, a startup item, and fakes for launchctl, Homebrew
    /// and the update feeds.
    private func world(_ root: TempDir, outside: TempDir) throws -> (AppsModel, LockedArray<[String]>) {
        for index in 0..<6 {
            try makeApp(root, "App\(index)", id: "com.example.app\(index)")
            try root.write("home/Library/Caches/com.example.app\(index)/c.bin", String(repeating: "c", count: 2_000))
        }
        // A leftover that is a link out of the home.
        try root.mkdir("home/Library/Application Support")
        try FileManager.default.createSymbolicLink(
            at: root.path("home/Library/Application Support/com.example.app0"), withDestinationURL: outside.path("keep"))
        try root.write(
            "home/Library/LaunchAgents/com.example.app1.helper.plist",
            #"<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>com.example.app1.helper</string><key>Program</key><string>/nowhere/helper</string></dict></plist>"#
        )
        let trash = Trash.folder(root.path("Trash"))
        let launchctl = LockedArray<[String]>([])
        let inventory = AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true, trash: trash)
        let tools = CommandLineToolsModel(
            source: CommandLineTools(
                home: root.path("home"), lock: OperationLock(url: root.path("op.lock")), locate: { _ in nil }, run: { _ in nil }))
        let updates = AppUpdatesModel(
            source: AppUpdates(
                applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil }, fetch: { _ in nil }),
            defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard, running: { [] })
        let model = AppsModel(
            inventory: inventory,
            startup: StartupItems(
                home: root.path("home"), trash: trash, systemFolders: [],
                launchctl: { arguments in
                    launchctl.append(arguments)
                    return ""
                }),
            tools: tools, updates: updates, state: { FixedSystemState() })
        return (model, launchctl)
    }

    @Test func randomUseNeverCrashesOrReachesOutsideTheHome() async throws {
        var fuzz = Fuzz(seed: 11)
        for _ in 0..<max(3, Fuzz.rounds / 100) {
            let root = try TempDir()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", String(repeating: "p", count: 5_000))
            let (model, launchctl) = try world(root, outside: outside)
            var running: [Task<Void, Never>] = []
            for _ in 0..<60 {
                switch fuzz.int(0..<14) {
                case 0: running.append(Task { await model.load() })
                case 1: model.stop()
                case 2: if let app = model.apps.randomElement(using: &fuzz) { model.selected.formSymmetricDifference([app.id]) }
                case 3:
                    if let leftover = model.apps.randomElement(using: &fuzz)?.leftovers.randomElement(using: &fuzz) {
                        model.toggle(leftover)
                    }
                case 4: await model.uninstallSelected()
                case 5: await model.clearDataSelected()
                case 6:
                    let trashed = (try? FileManager.default.subpathsOfDirectory(atPath: root.path("Trash").path)) ?? []
                    _ = await model.deleteFromTrash(trashed.prefix(2).map { root.path("Trash").appendingPathComponent($0).path })
                case 7: model.section = fuzz.pick(AppsModel.Section.allCases)
                case 8: model.search = fuzz.string(maxPieces: 3)
                case 9: model.sort = fuzz.pick(AppsModel.Sort.allCases)
                case 10: if let item = model.startupItems.randomElement(using: &fuzz) { _ = await model.remove(item) }
                case 11: if let item = model.startupItems.randomElement(using: &fuzz) { _ = await model.setEnabled(item, fuzz.bool()) }
                case 12:
                    running.append(Task { await model.updates.load() })
                    if fuzz.bool() { model.updates.stop() }
                default:
                    running.append(Task { await model.tools.load() })
                    if fuzz.bool() { model.tools.stop() }
                }
                if fuzz.int(0..<4) == 0 { await Task.yield() }
            }
            model.stop()
            model.updates.stop()
            model.tools.stop()
            for task in running { await task.value }
            // A load begun before Stop that had not started yet runs to its end; after that nothing is loading.
            #expect(!model.isLoading && !model.updates.isLoading && !model.tools.isLoading, "a load outlived Stop")
            let settled = (model.apps.map(\.id), model.startupItems.map(\.id), model.foundSoFar.map(\.id))
            try await Task.sleep(for: .milliseconds(30))
            #expect(settled == (model.apps.map(\.id), model.startupItems.map(\.id), model.foundSoFar.map(\.id)), "changed after Stop")
            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
            // launchctl was only asked about items in the fake home.
            for call in launchctl.values {
                #expect(
                    !call.contains {
                        $0.hasPrefix("/") && !$0.hasPrefix(root.url.path) && !$0.hasPrefix("/private" + root.url.path)
                            && $0 != "/nowhere/helper"
                    },
                    "\(call)")
            }
        }
    }
}
