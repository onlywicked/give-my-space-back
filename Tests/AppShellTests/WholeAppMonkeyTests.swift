import AppInventory
import AppsFeature
import CleanEngine
import CleanFeature
import DiskMapFeature
import DiskUsage
import Foundation
import Maintenance
import OptimizeFeature
import Platform
import RuleFormat
import RulesFeature
import TestSupport
import Testing

/// Every tab at once on one fake home, as when a person starts a scan, switches tab and starts another: Clean, AI Tools,
/// Apps, Disk Map, Optimize and Rules share the Never Clean list, the settings file and the cleanup lock. Random work
/// in all of them, much of it overlapping, never crashes, never reaches outside the home, leaves the shared files
/// readable, and ends with nothing still running.
@MainActor @Suite struct WholeAppMonkeyTests {
    private struct Tabs {
        let clean: CleanModel
        let ai: CleanModel
        let rules: RulesModel
        let apps: AppsModel
        let diskMap: DiskMapModel
        let optimize: OptimizeModel
    }

    private func makeApp(_ root: URL, _ name: String, id: String) throws {
        let contents = root.appendingPathComponent("Applications/\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(
            to: contents.appendingPathComponent("Info.plist"))
        try AppWorld.write(root, "Applications/\(name).app/Contents/MacOS/bin", "b")
        try AppWorld.write(root, "Library/Caches/\(id)/c.bin", String(repeating: "c", count: 3_000))
    }

    private func tabs(_ world: AppWorld) throws -> Tabs {
        let root = world.root
        for index in 0..<3 { try makeApp(root, "App\(index)", id: "com.example.app\(index)") }
        var config = world.config
        config.custom = root.appendingPathComponent("custom")
        let trash = Trash.folder(root.appendingPathComponent(".test-trash"))
        let storage: @Sendable (EngineConfig) -> StorageBreakdown = { _ in
            StorageBreakdown(total: 1, free: 1, parts: [], complete: true, measuredAt: Date())
        }
        let inventory = AppInventory(
            applicationFolders: [root.appendingPathComponent("Applications")], home: root, fullDiskAccess: true, trash: trash)
        let apps = AppsModel(
            inventory: inventory,
            startup: StartupItems(home: root, trash: trash, systemFolders: [], launchctl: { _ in "" }),
            tools: CommandLineToolsModel(
                source: CommandLineTools(home: root, lock: OperationLock(home: root), locate: { _ in nil }, run: { _ in nil })),
            updates: AppUpdatesModel(
                source: AppUpdates(
                    applicationFolders: [root.appendingPathComponent("Applications")], locate: { _ in nil }, run: { _ in nil },
                    fetch: { _ in nil }),
                defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard, running: { [] }),
            state: { FixedSystemState() })
        let diskMap = DiskMapModel(
            root: root, home: root, fullDiskAccess: true, trash: trash, usedInLastYear: { _ in false }, sizingBudget: 0,
            owners: { _ in [:] })
        diskMap.adminShell = RefusingShell()
        return Tabs(
            clean: CleanModel(config: config, state: world.busyState, measureStorage: storage, trash: trash, ollama: { nil }),
            ai: CleanModel(
                config: config, categories: [.aiTools], state: world.busyState, measureStorage: storage, trash: trash, ollama: { nil }),
            rules: RulesModel(config: config), apps: apps, diskMap: diskMap,
            optimize: OptimizeModel(
                check: { _ in .skip("None found") }, run: { $0.map { MaintenanceResult(taskID: $0.id, succeeded: true, message: "Done") } },
                defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard))
    }

    /// One random thing a person does on one tab. Long work is started and left running, as when they switch tab.
    private func act(_ tabs: Tabs, _ fuzz: inout Fuzz, running: inout [Task<Void, Never>]) async {
        let (clean, ai, rules, apps, diskMap, optimize) = (tabs.clean, tabs.ai, tabs.rules, tabs.apps, tabs.diskMap, tabs.optimize)
        switch fuzz.int(0..<16) {
        case 0: running.append(Task { await clean.scan() })
        case 1: running.append(Task { await ai.scan() })
        case 2: running.append(Task { await clean.remove(mode: .delete) })
        case 3: if let group = clean.groups.randomElement(using: &fuzz) { try? clean.neverClean(group) }
        case 4: if let id = rules.rules.randomElement(using: &fuzz)?.id { rules.setRule(id, on: fuzz.bool()) }
        case 5:
            let days = fuzz.int(0..<400)
            if let id = clean.groups.randomElement(using: &fuzz)?.id { running.append(Task { await clean.chooseAge(for: id, days: days) }) }
        case 6: running.append(Task { await apps.load() })
        case 7:
            if let app = apps.apps.randomElement(using: &fuzz) { apps.selected.formSymmetricDifference([app.id]) }
            running.append(Task { await apps.uninstallSelected() })
        case 8: running.append(Task { await diskMap.refresh() })
        case 9:
            if let item = diskMap.items.randomElement(using: &fuzz) {
                running.append(Task { _ = await diskMap.remove(item, mode: .trash) })
            }
        case 10: running.append(Task { await optimize.checkAll() })
        case 11: rules.reload(findings: clean.groups.flatMap(\.findings))
        case 12: clean.cancel()
        case 13: apps.stop()
        case 14: diskMap.stop()
        default: await Task.yield()
        }
    }

    @Test func everyTabAtOnceNeverCrashesOrReachesOutsideTheHome() async throws {
        var fuzz = Fuzz(seed: 73)
        var (sawFindings, sawApps, sawSizes) = (false, false, false)
        for _ in 0..<max(3, Fuzz.rounds / 100) {
            let world = try AppWorld()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", "p")
            try FileManager.default.createSymbolicLink(
                at: world.root.appendingPathComponent("code/out"), withDestinationURL: outside.path("keep"))
            let tabs = try tabs(world)
            var running: [Task<Void, Never>] = []
            for _ in 0..<80 {
                await act(tabs, &fuzz, running: &running)
                sawFindings = sawFindings || !tabs.clean.groups.isEmpty
                sawApps = sawApps || !tabs.apps.apps.isEmpty
                sawSizes = sawSizes || !tabs.diskMap.items.isEmpty
                if fuzz.int(0..<3) == 0 { await Task.yield() }
            }
            for task in running { await task.value }
            sawFindings = sawFindings || !tabs.clean.groups.isEmpty
            sawApps = sawApps || !tabs.apps.apps.isEmpty
            sawSizes = sawSizes || !tabs.diskMap.items.isEmpty
            tabs.clean.cancel()
            tabs.ai.cancel()
            tabs.apps.stop()
            tabs.diskMap.stop()
            tabs.optimize.stopChecking()
            #expect(tabs.clean.phase != .scanning && tabs.ai.phase != .scanning)
            #expect(!tabs.apps.isLoading && !tabs.diskMap.isWorking)
            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
            #expect((try? world.config.protectedItems()) != nil, "the Never Clean list was left unreadable")
            if FileManager.default.fileExists(atPath: world.config.settingsURL.path) {
                let data = try Data(contentsOf: world.config.settingsURL)
                #expect((try? JSONDecoder().decode(Settings.self, from: data)) != nil, "the settings file was left unreadable")
            }
        }
        #expect(sawFindings && sawApps && sawSizes, "the tabs did real work, so the checks above were tested")
    }
}

/// An administrator prompt that is always cancelled.
private struct RefusingShell: AdminShell {
    func run(_ commands: [[String]]) -> String? { nil }
}
