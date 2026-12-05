public import CleanEngine
public import DiskUsage
public import Foundation
public import Observation
public import Platform
public import RuleFormat

/// Findings of one rule, shown as one row on Results.
/// Space a tool manages itself, one per rule, shown for its size with the tool's own command. Never selectable.
public struct ManagedItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let paths: [String]
    public let bytes: Int64
    public let description: String
    public let manage: String?
    /// The section it shows in on Clean, next to the items its category removes.
    public var category: RuleCategory = .developer
    /// The apps its rule is about, for its row's icon.
    public var appIDs: [String] = []
}

public struct FindingGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let description: String
    public let rebuild: String?
    public let safety: Safety
    public let category: RuleCategory
    /// System items: removed as root, after macOS asks for the password.
    public var needsPassword = false
    /// Removable findings only; kept ones are listed in `CleanModel.kept`.
    public let findings: [Finding]
    /// Where the items are: the one item's path, or the folder they all share, with ~ for the home folder.
    public var location: String = ""
    /// What is checked again right before anything moves, in plain words.
    public var checks: [String] = []
    /// Its items are installers, each marked when its app is installed.
    public var marksInstalled = false
    /// The apps its rule is about, by bundle id, so its row can show the icon of the one installed.
    public var appIDs: [String] = []

    public var bytes: Int64 { findings.reduce(0) { $0 + $1.bytes } }

    /// The same group with other findings, keeping everything else about it.
    func with(findings: [Finding]) -> Self {
        var copy = Self(
            id: id, title: title, detail: detail, description: description, rebuild: rebuild, safety: safety, category: category,
            findings: findings)
        copy.needsPassword = needsPassword
        copy.location = location
        copy.checks = checks
        copy.marksInstalled = marksInstalled
        return copy
    }
}

public struct ScanStep: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case waiting, running, done }
    public let id: String
    public let title: String
    public var state: State
    public var bytes: Int64
}

public struct DoneSummary: Equatable, Sendable {
    public let mode: RemovalMode
    public let removedCount: Int
    public let bytesFreedNow: Int64
    public let bytesInTrash: Int64
    public let trashURLs: [String]
    public let skipped: [RemovalOutcome]

    public struct SkipReason: Equatable, Sendable {
        public let reason: String
        public let count: Int

        /// The reason for people: a keep reason's explanation, never its code like "in-use".
        public var words: String {
            let text = KeepReason(rawValue: reason)?.explanation ?? reason
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }

    /// Why items were skipped, each reason once with how many it kept, in the order they came up.
    public var skipReasons: [SkipReason] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for outcome in skipped {
            let reason = outcome.reason ?? "skipped"
            if counts[reason] == nil { order.append(reason) }
            counts[reason, default: 0] += 1
        }
        return order.map { SkipReason(reason: $0, count: counts[$0] ?? 0) }
    }
}

public enum CleanPhase: Equatable, Sendable {
    case ready, scanning, results
    case done(DoneSummary)
}

/// The Clean flow: Ready, Scanning, Results and Done, for a set of rule categories.
@MainActor @Observable
public final class CleanModel {
    public private(set) var phase: CleanPhase = .ready
    /// Every group the scan found; `groups` is what the screen shows.
    private var allGroups: [FindingGroup] = []
    /// The groups to show and choose from: only their findings inside `scope` when it is set.
    public internal(set) var groups: [FindingGroup] {
        get {
            guard let scope else { return allGroups }
            return allGroups.compactMap { group in
                let inside = group.findings.filter { Self.isInside($0.path, scope) }
                return inside.isEmpty ? nil : group.with(findings: inside)
            }
        }
        set { allGroups = newValue }
    }

    /// Disk Map's Review in Clean: only what is inside this folder is shown and chosen. Nil shows everything.
    public var scope: URL?

    static func isInside(_ path: String, _ folder: URL) -> Bool {
        let root = folder.standardizedFileURL.path
        return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
    public private(set) var kept: [Finding] = []
    /// Ollama's models, one by one, and whether its server answers so `ollama rm` can remove them. AI Tools only.
    public internal(set) var ollamaModels: [OllamaModel] = []
    public internal(set) var ollamaRunning = false
    public var safeBytes: Int64 { groups.filter { $0.safety == .safe }.reduce(0) { $0 + $1.bytes } }
    public var reviewBytes: Int64 { groups.filter { $0.safety == .checkFirst }.reduce(0) { $0 + $1.bytes } }
    public var manualBytes: Int64 { managed.reduce(0) { $0 + $1.bytes } }
    public var keptCount: Int { kept.count }
    /// Manual rules' items: Manage Separately.
    public private(set) var managed: [ManagedItem] = []
    public private(set) var steps: [ScanStep] = []
    public private(set) var foundBytes: Int64 = 0
    public private(set) var lastScan: Date?
    /// What the last scan found, kept after a clean removes it, so the screen can still say it.
    public private(set) var lastFoundBytes: Int64 = 0
    /// Rules that find things by age and stay off until the person picks one, like old chats.
    public internal(set) var ageChoices: [AgeChoice] = []
    public private(set) var isRemoving = false
    /// Why the last scan or removal could not run, such as an unreadable Never Clean list.
    public private(set) var problem: String?
    public var selected: Set<String> = []

    public let categories: Set<RuleCategory>
    public var config: EngineConfig {
        didSet { ruleCount = config.loadRules().rules.count }
    }
    /// How many rules are loaded, shown before the first scan.
    public private(set) var ruleCount = 0
    private let makeState: @Sendable () -> any SystemState
    /// What uses the disk, from the last scan that measured it. Shown at once on the next launch.
    public private(set) var storage: StorageBreakdown?
    /// The measurement started by the last scan; it can outlast the scan, since big folders take longer.
    public private(set) var storageMeasurement: Task<Void, Never>?
    private let storageCache: URL?
    private let measureStorage: (@Sendable (EngineConfig) -> StorageBreakdown)?
    var rules: [LoadedRule] = []
    private var scanTask: Task<Void, Never>?
    /// Counts scans, so a cancelled or replaced one changes nothing after.
    private(set) var generation = 0
    private let trash: Trash
    /// This Mac's Ollama, found again each time it is read, or nil when it is not installed.
    let ollama: @Sendable () -> OllamaModels?

    public init(
        config: EngineConfig,
        categories: Set<RuleCategory> = Set(RuleCategory.allCases).subtracting([.aiTools]),
        state: @escaping @Sendable () -> any SystemState = { LiveSystemState() },
        storageCache: URL? = nil,
        measureStorage: (@Sendable (EngineConfig) -> StorageBreakdown)? = nil,
        trash: Trash = .system,
        ollama: @escaping @Sendable () -> OllamaModels? = { OllamaModels.standard() }
    ) {
        self.ollama = ollama
        self.trash = trash
        self.config = config
        self.ruleCount = config.loadRules().rules.count
        self.categories = categories
        self.makeState = state
        self.storageCache = storageCache
        self.measureStorage = measureStorage
        self.storage = storageCache.flatMap(StorageBreakdown.load(from:))
        refreshAgeChoices()
    }

    public var isMeasuringStorage: Bool { storageMeasurement != nil }

    /// Measures what uses the disk when the screen opens, unless the last breakdown is under an hour old. Reading sizes
    /// changes nothing, so it runs before the first scan too.
    /// Measures again when the last breakdown is over an hour old. Nothing on the disk is read before the first scan.
    public func measureStorageIfStale(now: Date = Date()) {
        guard lastScan != nil else { return }
        if let storage, now.timeIntervalSince(storage.measuredAt) < 3_600 { return }
        startStorageMeasurement()
    }

    private func startStorageMeasurement() {
        guard let measureStorage, storageMeasurement == nil else { return }
        let config = config
        storageMeasurement = Task { [storageCache] in
            let breakdown = await Task.detached { measureStorage(config) }.value
            storage = breakdown
            if let storageCache { try? breakdown.save(to: storageCache) }
            storageMeasurement = nil
        }
    }

    public var selectedBytes: Int64 {
        groups.flatMap(\.findings).filter { selected.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    public var selectedCount: Int {
        groups.filter { isSelected($0) }.count
    }

    public var totalBytes: Int64 { groups.reduce(0) { $0 + $1.bytes } }

    public func isSelected(_ group: FindingGroup) -> Bool {
        group.findings.contains { selected.contains($0.id) }
    }

    public func toggle(_ group: FindingGroup) {
        let ids = Set(group.findings.map(\.id))
        if isSelected(group) { selected.subtract(ids) } else { selected.formUnion(ids) }
    }

    public func toggle(_ finding: Finding) {
        if selected.contains(finding.id) { selected.remove(finding.id) } else { selected.insert(finding.id) }
    }

    /// Adds the group's rule to the Never Clean list and takes the group out of the results.
    public func neverClean(_ group: FindingGroup) throws {
        try ProtectedItems.modify(at: config.protectedURL, home: config.home) { items in
            if !items.entries.contains(.rule(group.id)) { items.entries.append(.rule(group.id)) }
        }
        allGroups.removeAll { $0.id == group.id }
        selected.subtract(group.findings.map(\.id))
    }

    public func selectAll() { selected = Set(groups.flatMap(\.findings).map(\.id)) }
    public func selectNone() { selected = [] }
    /// Safe items, except system ones: those need the password, so the person ticks them when they want them.
    public func selectSafe() {
        selected = Set(groups.filter { $0.safety == .safe && !$0.needsPassword }.flatMap(\.findings).map(\.id))
    }

    /// Runs a fresh scan; a scan already running is cancelled first and its results discarded.
    public func scan() async {
        scanTask?.cancel()
        generation += 1
        let myGeneration = generation
        let task = Task { await runScan(generation: myGeneration) }
        scanTask = task
        await task.value
    }

    public func cancel() {
        scanTask?.cancel()
        generation += 1
        phase = .ready
    }

    /// Leaves Done: to what the scan found that is still there, or to the disk when nothing is left.
    public func finish() { phase = groups.isEmpty && managed.isEmpty ? .ready : .results }

    public func backToResults() { phase = groups.isEmpty && lastScan == nil ? .ready : .results }

    /// Whether the scan that began as `mine` is still the one the screen shows: not cancelled and not replaced.
    private func isCurrent(_ mine: Int) -> Bool { mine == generation && !Task.isCancelled }

    private func runScan(generation myGeneration: Int) async {
        // Cancelled before it began: it shows nothing and starts nothing.
        guard isCurrent(myGeneration) else { return }
        rules = config.scanRules().filter { categories.contains($0.rule.category) }
        let protected: ProtectedItems
        do {
            protected = try config.protectedItems()
            problem = nil
        } catch {
            problem = "\(error)"
            phase = .ready
            return
        }
        phase = .scanning
        foundBytes = 0
        steps = rules.map { ScanStep(id: $0.rule.id, title: $0.rule.name, state: .waiting, bytes: 0) }
        var found: [Finding] = []
        startStorageMeasurement()

        // Reading the live state runs lsof: never on the main thread.
        let makeState = makeState
        let state = await Task.detached { makeState() }.value
        guard isCurrent(myGeneration) else { return }
        let scanner = Scanner(rules: rules, matcher: config.matcher, state: state, protected: protected)
        for await event in scanner.run() {
            guard isCurrent(myGeneration) else { return }
            switch event {
            case .ruleStarted(let id):
                update(id) { $0.state = .running }
            case .finding(let finding):
                found.append(finding)
                if finding.keptReason == nil { foundBytes += finding.bytes }
            case .ruleFinished(let id, let bytes):
                update(id) {
                    $0.state = .done
                    $0.bytes = bytes
                }
            case .warning:
                break
            }
        }
        guard isCurrent(myGeneration) else { return }
        found = Finding.withoutOverlaps(found, rules: rules)
        groups = Groups.make(findings: found, rules: rules, home: config.home)
        kept = found.filter { $0.keptReason != nil && $0.keptReason != .manual }.sorted { $0.bytes > $1.bytes }
        let ruleByID = Dictionary(rules.map { ($0.rule.id, $0.rule) }, uniquingKeysWith: { first, _ in first })
        managed = Dictionary(grouping: found.filter { $0.keptReason == .manual }, by: \.ruleID).compactMap { ruleID, items in
            ruleByID[ruleID].map { rule in
                ManagedItem(
                    id: ruleID, name: rule.name, paths: items.sorted { $0.bytes > $1.bytes }.map(\.path),
                    bytes: items.reduce(0) { $0 + $1.bytes }, description: rule.description, manage: rule.manage,
                    category: rule.category, appIDs: Groups.appIDs(of: rule))
            }
        }
        .sorted { $0.bytes > $1.bytes }
        selectSafe()
        lastScan = Date()
        lastFoundBytes = totalBytes
        phase = .results
        if categories.contains(.aiTools) { await loadOllama() }
    }

    private func update(_ id: String, _ change: (inout ScanStep) -> Void) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        change(&steps[index])
    }

    /// Deletes items this flow moved to the Trash, holding the operation lock. Returns why it could not, or nil.
    public func freeNow(_ trashPaths: [String]) async -> String? {
        let lock = OperationLock(home: config.home)
        let result = await Task.detached {
            lock.run("Clean") { for path in trashPaths { try? FileManager.default.removeItem(atPath: path) } }
        }.value
        if case .busy(let holder) = result { return "Can't free it now: another cleanup is running (\(holder))" }
        return nil
    }

    /// Removes the selected findings with the given mode, re-checking each one first.
    public func remove(mode: RemovalMode) async {
        let chosen = groups.flatMap(\.findings).filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let protected: ProtectedItems
        do {
            protected = try config.protectedItems()
        } catch {
            problem = "\(error)"
            return
        }
        isRemoving = true
        let (rules, matcher, safety, makeState, trash) = (rules, config.matcher, config.safety, makeState, trash)
        // The live state (lsof) and the removal both run off the main thread.
        let outcomes = await Task.detached {
            Remover(rules: rules, matcher: matcher, state: makeState(), safety: safety, trash: trash, protected: protected).remove(
                chosen, mode: mode, dryRun: false)
        }.value
        isRemoving = false

        let bytesByID = Dictionary(chosen.map { ($0.id, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        let removed = outcomes.filter { $0.status != .skipped }
        let removedIDs = Set(removed.map(\.findingID))
        let summary = DoneSummary(
            mode: mode,
            removedCount: removed.count,
            bytesFreedNow: removed.reduce(0) { $0 + $1.bytesFreedNow },
            bytesInTrash: removed.filter { $0.status == .trashed }.reduce(0) { $0 + (bytesByID[$1.findingID] ?? 0) },
            trashURLs: removed.compactMap(\.trashURL),
            skipped: outcomes.filter { $0.status == .skipped }
        )
        allGroups = allGroups.compactMap { group in
            let rest = group.findings.filter { !removedIDs.contains($0.id) }
            return rest.isEmpty ? nil : group.with(findings: rest)
        }
        selected.subtract(removedIDs)
        phase = .done(summary)
    }
}
