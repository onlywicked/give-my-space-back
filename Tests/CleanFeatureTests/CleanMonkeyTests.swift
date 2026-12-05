import CleanEngine
import DiskUsage
import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanFeature

/// Random sequences of everything a person can do in Clean and AI Tools, in a fake home: scan, stop, tick, untick,
/// clean to the Trash or delete, never clean, choose an age, empty what was trashed. Nothing crashes, nothing outside
/// the fake home is touched, and a link out of the home is never followed.
@MainActor @Suite struct CleanMonkeyTests {
    @Test func randomUseNeverCrashesOrReachesOutsideTheHome() async throws {
        var fuzz = Fuzz(seed: 7)
        for _ in 0..<max(3, Fuzz.rounds / 100) {
            let world = try AppWorld()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", String(repeating: "p", count: 5_000))
            // A place a rule cleans, made a link to a folder outside the home.
            try FileManager.default.removeItem(at: world.root.appendingPathComponent(".bun/install/cache"))
            try FileManager.default.createSymbolicLink(
                at: world.root.appendingPathComponent(".bun/install/cache"), withDestinationURL: outside.path("keep"))
            let trash = Trash.folder(world.root.appendingPathComponent(".test-trash"))
            // A fake Ollama with two models, whose commands are only recorded.
            let ollamaDir = try TempDir()
            for name in ["tiny", "big"] {
                let manifest = #"{"config":{"digest":"sha256:c","size":5},"layers":[{"digest":"sha256:"# + name + #"","size":9000}]}"#
                try ollamaDir.write("models/manifests/registry.ollama.ai/library/\(name)/latest", manifest)
            }
            let ollamaCalls = LockedArray<[String]>([])
            // Every other command fails, as when Ollama's server is not running.
            let ollama = OllamaModels(folder: ollamaDir.path("models")) { arguments in
                ollamaCalls.append(arguments)
                return ProcessRunner.Result(status: ollamaCalls.values.count.isMultiple(of: 2) ? 0 : 1, output: "")
            }
            let model = CleanModel(
                config: world.config, categories: Set(RuleCategory.allCases), state: world.busyState,
                measureStorage: { _ in StorageBreakdown(total: 1, free: 1, parts: [], complete: true, measuredAt: Date()) },
                trash: trash, ollama: { ollama })
            var running: [Task<Void, Never>] = []
            for _ in 0..<60 {
                let findings = model.groups.flatMap(\.findings)
                switch fuzz.int(0..<13) {
                case 0: running.append(Task { await model.scan() })
                case 1: model.cancel()
                case 2: if let group = model.groups.randomElement(using: &fuzz) { model.toggle(group) }
                case 3: if let finding = findings.randomElement(using: &fuzz) { model.toggle(finding) }
                case 4: model.selectAll()
                case 5: model.selectNone()
                case 6: model.selectSafe()
                case 7: await model.remove(mode: fuzz.bool() ? .trash : .delete)
                case 8: model.finish()
                case 9: model.backToResults()
                case 10: if let group = model.groups.randomElement(using: &fuzz) { try? model.neverClean(group) }
                case 11: if let found = model.ollamaModels.randomElement(using: &fuzz) { _ = await model.remove(found) }
                default: await model.scan()
                }
                if fuzz.int(0..<4) == 0 { await Task.yield() }
            }
            model.cancel()
            for task in running { await task.value }
            // Once every scan has ended, the screen is never left saying it is scanning.
            #expect(model.phase != .scanning, "\(model.phase)")
            let settled = (model.phase, model.groups.map(\.id), model.selected)
            try await Task.sleep(for: .milliseconds(30))
            #expect(settled == (model.phase, model.groups.map(\.id), model.selected), "something changed after every scan ended")
            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
            #expect(FileManager.default.fileExists(atPath: world.root.path))
            // Ollama is only asked to list, or to remove a model it listed.
            #expect(ollamaCalls.values.allSatisfy { $0 == ["list"] || ($0.first == "rm" && ["tiny", "big"].contains($0.last ?? "")) })
        }
    }
}
