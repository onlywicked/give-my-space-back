import Foundation
import Platform
import TestSupport
import Testing

@testable import CleanEngine

@Suite struct OllamaModelsTests {
    private func manifest(_ dir: TempDir, _ path: String, layers: [(String, Int64)]) throws {
        let json: [String: Any] = [
            "config": ["digest": "sha256:cfg-\(path.hashValue)", "size": 500],
            "layers": layers.map { ["digest": $0.0, "size": $0.1] },
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        _ = try dir.write("models/manifests/\(path)", String(decoding: data, as: UTF8.self))
    }

    private func world() throws -> TempDir {
        let dir = try TempDir()
        try manifest(dir, "registry.ollama.ai/library/llama3.2/3b", layers: [("sha256:llama", 2_000_000_000)])
        try manifest(dir, "registry.ollama.ai/library/llama3.2/latest", layers: [("sha256:llama", 2_000_000_000)])
        try manifest(dir, "registry.ollama.ai/library/deepseek-r1/7b", layers: [("sha256:deep", 4_700_000_000)])
        try manifest(dir, "hf.co/someone/tiny/q4", layers: [("sha256:tiny", 100_000_000)])
        return dir
    }

    @Test func eachModelSaysWhatRemovingItFreesAndWhatItShares() throws {
        let dir = try world()
        let models = OllamaModels(folder: dir.path("models")) { _ in nil }.list()

        #expect(models.map(\.id) == ["deepseek-r1:7b", "hf.co/someone/tiny:q4", "llama3.2:3b", "llama3.2"])
        let tagged = try #require(models.first { $0.id == "llama3.2:3b" })
        #expect(tagged.bytes == 2_000_000_500)
        #expect(tagged.frees == 500, "only its own config; the 2 GB layer is shared")
        #expect(tagged.sharesWith == ["llama3.2"])
        #expect(models.first { $0.id == "deepseek-r1:7b" }?.frees == 4_700_000_500)
    }

    @Test func removalNeedsTheServerAndIsChecked() throws {
        let dir = try world()
        let ran = LockedArray<[String]>([])
        let serverUp = LockedArray<Bool>([false])
        let manifests = dir.path("models/manifests/registry.ollama.ai/library/deepseek-r1/7b")
        let ollama = OllamaModels(folder: dir.path("models")) { arguments in
            ran.append(arguments)
            if arguments == ["list"] {
                return serverUp.values[0] ? ProcessRunner.Result(status: 0, output: "") : ProcessRunner.Result(status: 1, output: "")
            }
            if arguments.first == "rm" { try? FileManager.default.removeItem(at: manifests) }
            return ProcessRunner.Result(status: 0, output: "")
        }
        let model = try #require(ollama.list().first { $0.id == "deepseek-r1:7b" })

        #expect(ollama.remove(model) == "Open Ollama to remove models")
        #expect(!ran.values.contains(["rm", "deepseek-r1:7b"]), "nothing runs while the server is off")
        serverUp.set(0, true)
        #expect(ollama.remove(model) == nil)
        #expect(ran.values.contains(["rm", "deepseek-r1:7b"]))
        #expect(!ollama.list().contains { $0.id == "deepseek-r1:7b" })
    }
}
