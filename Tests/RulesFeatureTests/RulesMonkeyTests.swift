import CleanEngine
import Foundation
import TestSupport
import Testing

@testable import RulesFeature

/// Random sequences of what a person can do in Rules, in a fake home: search, sort, turn rules off and on, make an
/// editable copy, open a rule's detail, reload. Nothing crashes, and copies only ever land in the fake custom folder.
@MainActor @Suite struct RulesMonkeyTests {
    @Test func randomUseNeverCrashesOrWritesOutsideTheHome() async throws {
        var fuzz = Fuzz(seed: 23)
        let world = try AppWorld()
        var config = world.config
        config.custom = world.root.appendingPathComponent("custom")
        let model = RulesModel(config: config)
        for _ in 0..<max(200, Fuzz.rounds) {
            let ids = model.rules.map(\.id)
            switch fuzz.int(0..<7) {
            case 0: model.search = fuzz.string(maxPieces: 3)
            case 1: model.sort = fuzz.pick(RulesModel.Sort.allCases)
            case 2: if let id = ids.randomElement(using: &fuzz) { model.setRule(id, on: fuzz.bool()) }
            case 3:
                if let id = ids.randomElement(using: &fuzz), let copy = model.editCopy(of: id) {
                    #expect(copy.standardizedFileURL.path.hasPrefix(world.root.standardizedFileURL.path), "\(copy.path)")
                }
            case 4: if let id = ids.randomElement(using: &fuzz) { _ = await model.detail(for: id) }
            case 5: model.reload(findings: [])
            default: model.focus = ids.randomElement(using: &fuzz)
            }
            _ = model.sections
        }
    }
}
