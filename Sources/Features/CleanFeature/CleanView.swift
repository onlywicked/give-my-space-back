import DesignSystem
import DiskUsage
import RuleFormat
public import SwiftUI

/// Words and behaviour that differ between the Clean and AI Tools tabs.
public struct FlowCopy: Sendable {
    let headline: String
    let intro: String
    let scanButton: String
    /// After the total on Results, given how many sections there are.
    let resultSuffix: @Sendable (Int) -> String
    let searchPrompt: String
    let emptyTitle: String
    let emptyDetail: String
    /// AI Tools sorts its results by tool and scans as soon as it opens, since it only looks in a few known places.
    let byTool: Bool

    public static let clean = Self(
        headline: "Find space you don’t need",
        intro: "Caches, build output and leftovers of apps you removed.",
        scanButton: "Scan Your Mac",
        resultSuffix: { _ in "you can get back" },
        searchPrompt: "Search results",
        emptyTitle: "Nothing to clean",
        emptyDetail: "The scan found no caches or leftovers worth removing.",
        byTool: false
    )

    public static let ai = Self(
        headline: "Clean up after your AI tools",
        intro: "Worktrees, old versions, caches and models your AI tools leave behind.",
        scanButton: "Scan AI Tools",
        resultSuffix: { $0 == 1 ? "used by 1 AI tool" : "used by \($0) AI tools" },
        searchPrompt: "Search AI tools",
        emptyTitle: "No AI tools found",
        emptyDetail: "Claude Code, Codex, Ollama and others show up here once you use them.",
        byTool: true
    )
}

public struct CleanView: View {
    let model: CleanModel
    let copy: FlowCopy
    @State private var reviewing: FindingGroup?
    let onOpenRule: (String) -> Void

    public init(model: CleanModel, copy: FlowCopy = .clean, onOpenRule: @escaping (String) -> Void = { _ in }) {
        self.model = model
        self.copy = copy
        self.onOpenRule = onOpenRule
    }

    public var body: some View {
        Group {
            if let group = reviewing {
                ReviewView(model: model, group: group) { reviewing = nil }
            } else {
                switch model.phase {
                case .ready, .scanning: ReadyView(model: model, copy: copy)
                case .results: ResultsView(model: model, copy: copy, onReview: { reviewing = $0 }, onOpenRule: onOpenRule)
                case .done(let summary): DoneView(model: model, summary: summary)
                }
            }
        }
    }
}

/// Colors for what uses the disk, shared by the storage bar and the result rows.
enum StorageColors {
    static func color(_ kind: StorageBreakdown.Kind) -> Color {
        switch kind {
        case .projects: Color(red: 0.353, green: 0.635, blue: 1)
        case .library: Color(red: 0.608, green: 0.482, blue: 1)
        case .aiTools: Color(red: 1, green: 0.561, blue: 0.784)
        case .apps: Color(red: 0.247, green: 0.816, blue: 0.788)
        case .documents: Color(red: 1, green: 0.702, blue: 0.251)
        case .other: Color.primary.opacity(0.38)
        }
    }

    static func label(_ kind: StorageBreakdown.Kind) -> String {
        switch kind {
        case .projects: "Projects"
        case .library: "Library"
        case .aiTools: "AI tools"
        case .apps: "Apps"
        case .documents: "Documents"
        case .other: "Other"
        }
    }

    static func symbol(_ category: RuleCategory) -> String { category.tileSymbol }

    static func color(_ category: RuleCategory) -> Color { category.tileColor }

}
