public import Foundation
public import Maintenance
public import Observation

/// Optimize: check every task, recommend the ones that found something, run them, and say what was done.
@MainActor @Observable
public final class OptimizeModel {
    public enum Phase: Equatable, Sendable {
        /// Nothing checked yet: the checks run only when the person asks.
        case notStarted
        case checking
        /// Some checks found something to fix.
        case recommended
        /// No check found anything.
        case healthy
        case running
        case done([MaintenanceResult])
    }

    public private(set) var phase: Phase = .notStarted
    public private(set) var checks: [String: TaskCheck] = [:]
    public var selected: Set<String> = []
    /// Every task with its own checkbox, in place of the recommendation.
    public var showsAll = false
    /// Tasks the person chose never to run: not checked, recommended or ticked until allowed again.
    public private(set) var neverRun: Set<String>
    private let defaults: UserDefaults
    private static let neverRunKey = "optimizeNeverRun"

    private let check: @Sendable (MaintenanceTask) -> TaskCheck
    private let run: @Sendable ([MaintenanceTask]) async -> [MaintenanceResult]

    public init(
        check: @escaping @Sendable (MaintenanceTask) -> TaskCheck = { MaintenanceChecks.check($0, .live) },
        run: @escaping @Sendable ([MaintenanceTask]) async -> [MaintenanceResult] = OptimizeModel.runLive,
        defaults: UserDefaults = .standard
    ) {
        self.check = check
        self.run = run
        self.defaults = defaults
        neverRun = Set(defaults.stringArray(forKey: Self.neverRunKey) ?? [])
    }

    nonisolated static let neverRunNote = TaskCheck.skip("You chose never to run it")

    /// Adds a task to, or takes it off, the list of tasks never to run. Allowed again, it is checked again at once.
    public func setNeverRun(_ id: String, _ on: Bool) {
        if on { neverRun.insert(id) } else { neverRun.remove(id) }
        defaults.set(neverRun.sorted(), forKey: Self.neverRunKey)
        if on {
            selected.remove(id)
            if !checks.isEmpty { checks[id] = Self.neverRunNote }
        } else if !checks.isEmpty, let task = tasks.first(where: { $0.id == id }) {
            checks[id] = check(task)
        }
    }

    public var tasks: [MaintenanceTask] { MaintenanceTask.all }
    public var checked: Int { checks.count }
    /// The tasks whose check found something, in task order.
    public var recommended: [MaintenanceTask] {
        tasks.filter { if case .found = checks[$0.id] { true } else { false } }
    }
    public var chosen: [MaintenanceTask] { tasks.filter { selected.contains($0.id) } }

    /// The task being checked while checks run, for the progress line.
    public var checking: MaintenanceTask? { tasks.first { checks[$0.id] == nil } }

    /// Runs every check at once; each shows as soon as it is done. Found tasks are selected.
    public func checkAll() async {
        checkGeneration += 1
        let mine = checkGeneration
        phase = .checking
        checks = [:]
        let check = check
        await withTaskGroup(of: (String, TaskCheck).self) { group in
            let neverRun = neverRun
            for task in tasks {
                group.addTask { (task.id, neverRun.contains(task.id) ? Self.neverRunNote : check(task)) }
            }
            for await (id, result) in group where mine == checkGeneration { checks[id] = result }
        }
        guard mine == checkGeneration else { return }
        selected = Set(recommended.map(\.id))
        phase = recommended.isEmpty ? .healthy : .recommended
    }

    /// Stops checking and goes back to the start. Checks still running end on their own; what they find is dropped.
    public func stopChecking() {
        checkGeneration += 1
        checks = [:]
        phase = .notStarted
    }

    private var checkGeneration = 0

    public func runSelected() async {
        let chosen = chosen.filter { checks[$0.id]?.canRun == true }
        guard !chosen.isEmpty else { return }
        phase = .running
        let results = await run(chosen)
        selected = []
        showsAll = false
        phase = .done(results)
    }

    /// Leaves the results and checks again, so the screen shows what is left.
    public func finish() async {
        await checkAll()
    }

    /// Tasks for the current user run first, then the ones that need an administrator, through the admin helper.
    nonisolated public static func runLive(_ tasks: [MaintenanceTask]) async -> [MaintenanceResult] {
        await Task.detached { MaintenanceRunner.runUserTasks(tasks) + MaintenanceRunner.runAdminTasks(tasks) }.value
    }
}
