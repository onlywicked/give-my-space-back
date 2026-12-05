public import CleanEngine
import DesignSystem
import SwiftUI

extension CleanModel {
    /// Reads Ollama's models and asks whether its server answers, off the main thread.
    func loadOllama() async {
        let find = ollama
        let (models, running) = await Task.detached { () -> ([OllamaModel], Bool) in
            guard let ollama = find() else { return ([], false) }
            let models = ollama.list()
            return (models, models.isEmpty ? false : ollama.serverAnswers())
        }.value
        ollamaModels = models
        ollamaRunning = running
    }

    /// Removes one model with Ollama's own command, then reads the list again. Returns why it was not removed.
    public func remove(_ model: OllamaModel) async -> String? {
        let find = ollama
        let problem = await Task.detached { find()?.remove(model) ?? "Ollama is not on this Mac" }.value
        await loadOllama()
        return problem
    }
}

/// One Ollama model: what removing it frees, or which models share its files, and a Remove button.
struct OllamaModelRow: View {
    let model: OllamaModel
    let running: Bool
    let look: FindingGroup.Look
    let remove: () -> Void

    private var subtitle: String {
        if model.frees * 10 >= model.bytes { return "Frees \(Format.bytes(model.frees))" }
        return "Shares its files with \(model.sharesWith.joined(separator: ", "))"
    }

    var body: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 15, height: 1)
            ItemRowLabel(symbol: look.symbol, color: look.color, title: model.id, subtitle: subtitle, appIDs: AITool.appIDs("Ollama"))
            Spacer(minLength: 12)
            Button("Remove", action: remove).secondaryActionStyle().disabled(!running)
            Text(Format.bytes(model.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(
                width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }
}
