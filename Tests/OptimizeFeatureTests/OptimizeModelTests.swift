import Foundation
import Maintenance
import Testing

@testable import OptimizeFeature

@MainActor struct OptimizeModelTests {
    private func model(found: Set<String>, ran: LockedRuns = LockedRuns()) -> OptimizeModel {
        OptimizeModel(
            check: { found.contains($0.id) ? .found("2 found") : .skip("None found") },
            run: { tasks in
                ran.add(tasks.map(\.id))
                return tasks.map { MaintenanceResult(taskID: $0.id, succeeded: true, message: "2 moved to the Trash") }
            })
    }

    @Test func recommendsWhatTheChecksFoundAndSelectsIt() async {
        let model = model(found: ["remove-broken-launch-agents", "repair-preferences"])
        #expect(model.phase == .notStarted, "nothing is checked until the person asks")
        #expect(model.checks.isEmpty)

        await model.checkAll()

        #expect(model.phase == .recommended)
        #expect(Set(model.recommended.map(\.id)) == ["remove-broken-launch-agents", "repair-preferences"])
        #expect(model.selected == ["remove-broken-launch-agents", "repair-preferences"])
    }

    @Test func nothingFoundIsHealthy() async {
        let model = model(found: [])
        await model.checkAll()
        #expect(model.phase == .healthy)
        #expect(model.selected.isEmpty)
    }

    @Test func runningShowsWhatWasDoneThenChecksAgain() async {
        let ran = LockedRuns()
        let model = model(found: ["repair-preferences"], ran: ran)
        await model.checkAll()

        await model.runSelected()

        guard case .done(let results) = model.phase else {
            Issue.record("expected done, got \(model.phase)")
            return
        }
        #expect(results.map(\.taskID) == ["repair-preferences"])
        #expect(ran.runs == [["repair-preferences"]])
        await model.finish()
        #expect(model.phase == .recommended, "checked again after Done")
    }
    @Test func aTaskYouChoseNeverToRunIsNotCheckedRecommendedOrTicked() async throws {
        let defaults = try #require(UserDefaults(suiteName: "gmsb-test-\(UUID().uuidString)"))
        let checked = LockedRuns()
        let model = OptimizeModel(
            check: { task in
                checked.add([task.id])
                return .found("2 found")
            },
            run: { $0.map { MaintenanceResult(taskID: $0.id, succeeded: true, message: nil) } }, defaults: defaults)

        model.setNeverRun("repair-preferences", true)
        await model.checkAll()

        #expect(model.checks["repair-preferences"] == .skip("You chose never to run it"))
        #expect(!checked.runs.flatMap { $0 }.contains("repair-preferences"), "its check does not even run")
        #expect(!model.selected.contains("repair-preferences"))
        #expect(OptimizeModel(defaults: defaults).neverRun == ["repair-preferences"], "remembered")
        model.setNeverRun("repair-preferences", false)
        #expect(model.checks["repair-preferences"] == .found("2 found"), "checked again once allowed")
    }
}

/// Records which tasks a fake run was given.
final class LockedRuns: @unchecked Sendable {
    private var stored: [[String]] = []
    private let lock = NSLock()
    var runs: [[String]] { lock.withLock { stored } }
    func add(_ ids: [String]) { lock.withLock { stored.append(ids) } }

}

@MainActor @Suite struct OptimizeStopTests {
    @Test func stoppingTheChecksGoesBackToTheStart() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let model = OptimizeModel(
            check: { _ in
                Thread.sleep(forTimeInterval: 0.2)
                return .found("1 found")
            },
            run: { _ in [] }, defaults: defaults)
        let checking = Task { await model.checkAll() }
        for _ in 0..<2000 where model.phase != .checking { try? await Task.sleep(for: .milliseconds(1)) }
        model.stopChecking()
        #expect(model.phase == .notStarted && model.checks.isEmpty)
        await checking.value
        #expect(model.phase == .notStarted, "checks that finish after Stop change nothing")
        #expect(model.selected.isEmpty)
    }
}
