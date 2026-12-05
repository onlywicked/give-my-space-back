import Foundation
import Maintenance
import Platform
import TestSupport
import Testing

@testable import OptimizeFeature

/// Random sequences of what a person can do in Optimize, with checks that answer at random and tasks that only record
/// that they ran: check, stop, tick, show all, never run a task, allow it again, run, finish. Nothing crashes, a task
/// is only ever run when its check let it, and never one the person chose never to run.
@MainActor @Suite struct OptimizeMonkeyTests {
    @Test func randomUseNeverCrashesOrRunsWhatItShouldNot() async throws {
        var fuzz = Fuzz(seed: 17)
        let ran = LockedArray<[String]>([])
        let answers: [TaskCheck] = [.found("2 found"), .ready(note: "1 found"), .skip("None found"), .skip("Quit Codex first")]
        var answerFuzz = Fuzz(seed: 19)
        let picks = LockedArray<Int>((0..<200).map { _ in answerFuzz.int(0..<4) })
        let counter = LockedArray<Int>([0])
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let model = OptimizeModel(
            check: { _ in
                let index = counter.values[0]
                counter.set(0, index + 1)
                return answers[picks.values[index % 200]]
            },
            run: { tasks in
                ran.append(tasks.map(\.id))
                return tasks.map { MaintenanceResult(taskID: $0.id, succeeded: true, message: "Done") }
            },
            defaults: defaults)
        var running: [Task<Void, Never>] = []
        for _ in 0..<max(200, Fuzz.rounds) {
            switch fuzz.int(0..<9) {
            case 0: running.append(Task { await model.checkAll() })
            case 1: model.stopChecking()
            case 2: if let task = model.tasks.randomElement(using: &fuzz) { model.selected.formSymmetricDifference([task.id]) }
            case 3: model.showsAll.toggle()
            case 4: if let task = model.tasks.randomElement(using: &fuzz) { model.setNeverRun(task.id, fuzz.bool()) }
            case 5:
                let checks = model.checks
                let never = model.neverRun
                let chosen: [String] = model.chosen.filter { checks[$0.id]?.canRun == true }.map { $0.id }
                let before = ran.values.count
                await model.runSelected()
                if ran.values.count > before {
                    let last: Set<String> = Set(ran.values.last ?? [])
                    #expect(last.isSubset(of: Set(chosen)), "only tasks whose check let them")
                    #expect(last.isDisjoint(with: never), "never a task chosen never to run")
                }
            case 6: await model.finish()
            case 7: await model.checkAll()
            default: await Task.yield()
            }
        }
        model.stopChecking()
        for task in running { await task.value }
        #expect(model.phase != .checking && model.phase != .running, "\(model.phase)")
        #expect(
            model.tasks.allSatisfy { model.checks[$0.id] != nil } || model.phase == .notStarted, "a finished check left tasks unchecked")
    }
}
