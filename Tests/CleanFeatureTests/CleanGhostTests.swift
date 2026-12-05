import CleanEngine
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanFeature

/// A scan that was cancelled or replaced leaves nothing behind: the screen is never stuck on scanning, and what it
/// found never shows up later.
@MainActor @Suite struct CleanGhostTests {
    /// Starts a scan and returns once it has begun, before it shows the scanning screen.
    private func startScan(_ model: CleanModel) async -> Task<Void, Never> {
        let before = model.generation
        let scan = Task { await model.scan() }
        while model.generation == before { await Task.yield() }
        return scan
    }

    @Test func cancellingRightAfterStartingNeverLeavesTheScreenScanning() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        let scan = await startScan(model)
        model.cancel()
        await scan.value
        #expect(model.phase == .ready, "\(model.phase)")
        #expect(model.groups.isEmpty, "nothing a cancelled scan found is shown")
    }

    @Test func cancellingAtAnyMomentAlwaysEndsReady() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        for yields in 0..<12 {
            let scan = await startScan(model)
            for _ in 0..<yields { await Task.yield() }
            model.cancel()
            await scan.value
            #expect(model.phase == .ready, "cancelled after \(yields) yields: \(model.phase)")
        }
        await model.scan()
        #expect(model.phase == .results, "a scan after all those still finishes")
        #expect(!model.groups.isEmpty)
    }

    @Test func aReplacedScanNeverOverwritesTheOneThatReplacedIt() async throws {
        let world = try AppWorld()
        let model = CleanModel(config: world.config, state: world.busyState)
        for yields in 0..<8 {
            let first = Task { await model.scan() }
            for _ in 0..<yields { await Task.yield() }
            let second = Task { await model.scan() }
            await first.value
            await second.value
            #expect(model.phase == .results, "replaced after \(yields) yields: \(model.phase)")
            #expect(model.steps.allSatisfy { $0.state == .done }, "every step of the scan shown finished")
        }
    }
}

/// AI Tools reads and removes Ollama's models only through the Ollama it is given, so tests never reach the real one.
@MainActor @Suite struct CleanOllamaTests {
    @Test func modelsAreListedAndRemovedThroughTheOllamaGiven() async throws {
        let world = try AppWorld()
        let dir = try TempDir()
        let manifest = #"{"config":{"digest":"sha256:c","size":5},"layers":[{"digest":"sha256:m","size":9000}]}"#
        try dir.write("models/manifests/registry.ollama.ai/library/tiny/latest", manifest)
        let calls = LockedArray<[String]>([])
        let ollama = OllamaModels(folder: dir.path("models")) { arguments in
            calls.append(arguments)
            return ProcessRunner.Result(status: 0, output: "")
        }
        let model = CleanModel(config: world.config, categories: [.aiTools], state: world.busyState, ollama: { ollama })

        await model.scan()
        #expect(model.ollamaModels.map(\.id) == ["tiny"])
        let tiny = try #require(model.ollamaModels.first)
        _ = await model.remove(tiny)
        #expect(calls.values.contains(["rm", "tiny"]), "\(calls.values)")
    }
}
