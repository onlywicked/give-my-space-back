import SwiftUI

/// The AI tool a rule cleans up after, read from its id: `ai.<tool>.<what>`.
enum AITool {
    private static let names: [String: String] = [
        "claude": "Claude Code", "claude-code": "Claude Code", "claude-desktop": "Claude", "codex": "Codex", "codex-app": "Codex",
        "chatgpt": "ChatGPT", "antigravity": "Antigravity", "herdr": "Herdr", "huggingface": "Hugging Face", "lmstudio": "LM Studio",
        "ollama": "Ollama",
    ]

    static func name(forRuleID id: String) -> String {
        let parts = id.split(separator: ".")
        guard parts.count >= 3, parts[0] == "ai" else { return "Other" }
        let tool = String(parts[1])
        return names[tool] ?? tool.prefix(1).uppercased() + tool.dropFirst()
    }

    /// The desktop app that is the tool, for its icon. A command line tool, like Claude Code, has none.
    static func appIDs(_ name: String) -> [String] {
        switch name {
        case "Claude": ["com.anthropic.claudefordesktop"]
        case "ChatGPT": ["com.openai.chat", "com.openai.codex"]
        case "Ollama": ["com.electron.ollama"]
        case "LM Studio": ["ai.elementlabs.lmstudio", "com.lmstudio.lmstudio"]
        case "Antigravity": ["com.google.antigravity"]
        default: []
        }
    }

    /// The tile color of each tool's items, close to the tool's own brand.
    static func color(_ name: String) -> Color {
        switch name {
        case "Claude Code", "Claude": Color(red: 0.93, green: 0.47, blue: 0.27)
        case "Codex": Color(white: 0.5)
        case "ChatGPT": Color(red: 0.06, green: 0.64, blue: 0.5)
        case "Ollama": Color(white: 0.72)
        case "LM Studio": Color(red: 0.6, green: 0.45, blue: 0.95)
        case "Hugging Face": Color(red: 1, green: 0.78, blue: 0.2)
        case "Antigravity": Color(red: 0.36, green: 0.6, blue: 1)
        default: Color(red: 1, green: 0.56, blue: 0.78)
        }
    }
}
