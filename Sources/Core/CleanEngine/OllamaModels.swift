public import Foundation
package import Platform

/// A model Ollama downloaded: one manifest naming its layers, which other models may share.
public struct OllamaModel: Identifiable, Equatable, Sendable {
    /// The name `ollama rm` takes, like `llama3.2:3b`; `latest` is left off, as Ollama shows it.
    public let id: String
    /// All its layers.
    public let bytes: Int64
    /// Only the layers no other model uses: what removing it gives back.
    public let frees: Int64
    /// Other models that use some of its layers.
    public let sharesWith: [String]
}

/// Ollama's models in `~/.ollama/models`, removed only through Ollama's own `ollama rm`, which needs its server.
public struct OllamaModels: Sendable {
    public let folder: URL
    package let run: @Sendable ([String]) -> ProcessRunner.Result?

    package init(folder: URL, run: @escaping @Sendable ([String]) -> ProcessRunner.Result?) {
        self.folder = folder
        self.run = run
    }

    /// This Mac: `~/.ollama/models` and the `ollama` command, from Homebrew, the app or the folders package managers use.
    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self? {
        let app = "/Applications/Ollama.app/Contents/Resources/ollama"
        guard let command = CommandSearch(home: home).locate("ollama") ?? (FileManager.default.isExecutableFile(atPath: app) ? app : nil)
        else { return nil }
        return Self(folder: home.appendingPathComponent(".ollama/models")) { ProcessRunner.run(command, $0, timeout: 120) }
    }

    /// Every model, largest gain first. A model in Ollama's own library shows as `name` or `name:tag`; others keep
    /// their registry and namespace.
    public func list() -> [OllamaModel] {
        let manifests = folder.appendingPathComponent("manifests")
        var found: [(name: String, layers: [String: Int64])] = []
        let fm = FileManager.default
        for registry in children(manifests) {
            for namespace in children(registry) {
                for model in children(namespace) {
                    for tag in children(model) {
                        guard let data = fm.contents(atPath: tag.path),
                            let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                        else { continue }
                        let entries = ((manifest["layers"] as? [[String: Any]]) ?? []) + [(manifest["config"] as? [String: Any]) ?? [:]]
                        var layers: [String: Int64] = [:]
                        for entry in entries {
                            if let digest = entry["digest"] as? String, let size = (entry["size"] as? NSNumber)?.int64Value {
                                layers[digest] = size
                            }
                        }
                        let base =
                            registry.lastPathComponent == "registry.ollama.ai" && namespace.lastPathComponent == "library"
                            ? model.lastPathComponent
                            : "\(registry.lastPathComponent)/\(namespace.lastPathComponent)/\(model.lastPathComponent)"
                        found.append((tag.lastPathComponent == "latest" ? base : "\(base):\(tag.lastPathComponent)", layers))
                    }
                }
            }
        }
        return found.map { model in
            let others = found.filter { $0.name != model.name }
            let shared = Set(others.flatMap(\.layers.keys))
            return OllamaModel(
                id: model.name, bytes: model.layers.values.reduce(0, +),
                frees: model.layers.filter { !shared.contains($0.key) }.values.reduce(0, +),
                sharesWith: others.filter { !Set($0.layers.keys).isDisjoint(with: model.layers.keys) }.map(\.name).sorted())
        }
        .sorted { ($0.frees, $0.bytes) > ($1.frees, $1.bytes) }
    }

    /// Ollama's server answers: `ollama list` only works while it runs.
    public func serverAnswers() -> Bool { run(["list"])?.status == 0 }

    /// Removes one model with `ollama rm`, then checks it is no longer listed. Returns why it was not removed.
    public func remove(_ model: OllamaModel) -> String? {
        guard serverAnswers() else { return "Open Ollama to remove models" }
        guard run(["rm", model.id])?.status == 0 else { return "Ollama could not remove \(model.id)" }
        return list().contains { $0.id == model.id } ? "Ollama did not remove \(model.id)" : nil
    }

    private func children(_ url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.path < $1.path }
    }
}
