import DesignSystem
import SwiftUI

/// AI Tools while it scans: each tool's section fills in when that tool is done, and the tool being checked shows
/// placeholder rows. "Claude Code done, now Codex" says where it is.
struct AIScanProgress: View {
    let model: CleanModel

    /// The tools in scan order, each with its steps.
    private var tools: [(name: String, steps: [ScanStep])] {
        var order: [String] = []
        var byTool: [String: [ScanStep]] = [:]
        for step in model.steps {
            let tool = AITool.name(forRuleID: step.id)
            if byTool[tool] == nil { order.append(tool) }
            byTool[tool, default: []].append(step)
        }
        return order.map { ($0, byTool[$0] ?? []) }
    }

    var body: some View {
        let tools = tools
        let done = tools.filter { $0.steps.allSatisfy { $0.state == .done } }
        let current = tools.first { !$0.steps.allSatisfy { $0.state == .done } }
        let finishedSteps = model.steps.filter { $0.state == .done }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Looking at your AI tools").font(.system(size: 20, weight: .bold))
                Spacer()
                Button("Stop") { model.cancel() }.secondaryActionStyle().keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.top, 4)
            HStack(spacing: 10) {
                Text(line(done: done.last?.name, current: current?.name)).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                ProgressLine(
                    fraction: model.steps.isEmpty ? 0 : Double(finishedSteps) / Double(model.steps.count),
                    colors: [Color(red: 0.49, green: 0.72, blue: 1), .blue]
                )
                .frame(width: 160)
            }
            .padding(.horizontal, 40)
            .padding(.top, 18)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(done.filter { $0.steps.contains { $0.bytes > 0 } }, id: \.name) { tool in
                        let found = tool.steps.filter { $0.bytes > 0 }
                        SectionHeading(title: tool.name, bytes: found.reduce(0) { $0 + $1.bytes })
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, step in
                            row(step, tool: tool.name).rowDivider(index > 0)
                        }
                    }
                    if let current {
                        SectionHeading(title: current.name, bytes: 0)
                        ForEach(0..<2, id: \.self) { index in placeholder(index).rowDivider(index > 0) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityLabel("Looking at your AI tools")
    }

    private func line(done: String?, current: String?) -> String {
        switch (done, current) {
        case (let done?, let current?): "\(done) done, now \(current)"
        case (nil, let current?): "Starting with \(current)"
        default: "Finishing"
        }
    }

    private func row(_ step: ScanStep, tool: String) -> some View {
        let look = FindingGroup.Look(symbol: "sparkle", color: AITool.color(tool), tool: tool)
        return HStack(spacing: 12) {
            Color.clear.frame(width: 15, height: 1)
            ItemRowLabel(
                symbol: look.symbol, color: look.color, title: look.title(step.title),
                subtitle: model.ruleDescription(step.id).flatMap(FindingGroup.consequence(of:)) ?? "", appIDs: model.ruleAppIDs(step.id))
            Spacer(minLength: 12)
            Text(Format.bytes(step.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    private func placeholder(_ index: Int) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Color.primary.opacity(0.1)).frame(width: CGFloat(170 - index * 30), height: 9)
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: CGFloat(220 - index * 40), height: 7)
            }
            Spacer()
            Capsule().fill(Color.primary.opacity(0.08)).frame(width: 52, height: 9)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }
}
