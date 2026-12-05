public import AppsFeature
public import CleanEngine
public import CleanFeature
public import DesignSystem
public import DiskMapFeature
import DiskUsage
import Foundation
public import Observation
public import OptimizeFeature
import Platform
import RuleFormat
public import RulesFeature

/// App-wide state: the selected tab and one model per flow.
@MainActor @Observable
public final class AppState {
    public var tab: AppTab = .clean
    /// Rechecked whenever the app becomes active, since the person may have just changed it in System Settings.
    public private(set) var hasFullDiskAccess = DiskAccess.probeFullDiskAccess()
    public var settings: Settings
    public let clean: CleanModel
    public let ai: CleanModel
    public let rules: RulesModel
    public let apps = AppsModel()
    public let optimize = OptimizeModel()
    /// Free space for the menu bar item, read once a minute.
    public let freeSpace = FreeSpace()
    /// The app's own updates.
    public let updater = AppUpdater()
    /// Disk Map starts at the whole startup disk.
    public let diskMap = DiskMapModel(
        root: URL(fileURLWithPath: "/"), home: FileManager.default.homeDirectoryForCurrentUser,
        savedScans: .standard(home: FileManager.default.homeDirectoryForCurrentUser))

    public init() {
        let settings = Settings.load(from: Settings.defaultURL)
        self.settings = settings
        diskMap.snapshotList = { OtherSnapshots.listLive() }
        let config = Self.config(for: settings)
        clean = CleanModel(
            config: config, storageCache: StorageBreakdown.defaultCacheURL,
            measureStorage: { config in
                let disk = StorageBreakdown.startupDisk()
                return StorageBreakdown.measure(
                    .standard(home: config.home, projectRoots: config.projectRoots), access: DiskAccess.current(home: config.home),
                    used: disk.used, free: disk.free)
            })
        ai = CleanModel(config: config, categories: [.aiTools], storageCache: StorageBreakdown.defaultCacheURL)
        rules = RulesModel(config: config)
        freeSpace.start()
    }

    static func config(for settings: Settings) -> EngineConfig {
        var config = EngineConfig.standard()
        if let roots = settings.projectRoots, !roots.isEmpty {
            config.projectRoots = roots.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        }
        return config
    }

    /// Saves what the Settings window owns (removal mode and project folders) without touching rule switches that the
    /// Rules tab saved meanwhile.
    public func saveSettings() {
        let (mode, roots) = (settings.removalMode, settings.projectRoots)
        try? Settings.update(at: Settings.defaultURL) {
            $0.removalMode = mode
            $0.projectRoots = roots
        }
        clean.config = Self.config(for: settings)
        rules.config = clean.config
        ai.config = clean.config
    }

    public func recheckDiskAccess() async {
        let now = DiskAccess.probeFullDiskAccess()
        guard now != hasFullDiskAccess else { return }
        hasFullDiskAccess = now
        await diskMap.recheckAccess()
    }

    /// Findings from the last Clean and AI Tools scans, for the Rules tab.
    public var latestFindings: [Finding] {
        [clean, ai].flatMap { $0.groups.flatMap(\.findings) + $0.kept }
    }
}
