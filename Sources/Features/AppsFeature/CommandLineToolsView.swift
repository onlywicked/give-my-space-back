import AppInventory
import DesignSystem
import SwiftUI

/// Command line tools by manager, the focused one's details, and Uninstall.
struct CommandLineToolsView: View {
    let model: CommandLineToolsModel
    @State private var focusedID: String?
    @State private var problem: String?

    private var focused: CommandLineTool? { model.visible.first { $0.id == focusedID } ?? model.visible.first }

    var body: some View {
        if model.isLoading && model.tools.isEmpty {
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Asking Homebrew, npm, pipx and uv what they installed").font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7))
                Button("Stop") { model.stop() }.secondaryActionStyle().keyboardShortcut(.cancelAction).padding(.top, 8)
            }
            .centeredInTab()
        } else if model.stopped && model.tools.isEmpty {
            StoppedView(title: "Listing stopped", button: "List Again") { Task { await model.load() } }
        } else if model.visible.isEmpty {
            // AppsView shows the empty or no-match screen over the whole tab.
            Color.clear
        } else {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    list
                    if let focused { ToolPanel(tool: focused, data: model.source.aiData(of: focused)).frame(width: 360) }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                footer
            }
        }
    }

    private var list: some View {
        @Bindable var model = self.model
        let shown = model.visible
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                SelectAllBox(state: selectionState, action: toggleAll) {
                    Text("\(model.tools.count) \(model.tools.count == 1 ? "tool" : "tools")").font(.system(size: 13, weight: .semibold))
                }
                Text(Format.bytes(model.tools.reduce(0) { $0 + $1.bytes })).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                    .monospacedDigit()
                Spacer()
                SortMenu(selection: $model.sort)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(CommandLineTool.Manager.allCases, id: \.self) { manager in
                        let tools = shown.filter { $0.manager == manager }
                        if !tools.isEmpty {
                            HStack(spacing: 8) {
                                Text(manager.rawValue).font(.system(size: 13, weight: .semibold))
                                Text(Format.bytes(tools.reduce(0) { $0 + $1.bytes })).font(.system(size: 12))
                                    .foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, manager == .homebrew ? 4 : 14)
                            .padding(.bottom, 6)
                            ForEach(Array(tools.enumerated()), id: \.element.id) { index, tool in
                                ToolRow(
                                    tool: tool, selected: model.selected.contains(tool.id), focused: tool.id == focused?.id,
                                    first: index == 0,
                                    toggle: {
                                        model.toggle(tool)
                                        focusedID = tool.id
                                    }, focus: { focusedID = tool.id })
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var footer: some View {
        let count = model.selected.count
        return BottomBar {
            VStack(alignment: .leading, spacing: 3) {
                Text(count == 0 ? "No tools selected" : "\(count) \(count == 1 ? "tool" : "tools") selected").fontWeight(.semibold)
                Text(problem ?? (count == 0 ? "Tick tools to uninstall them" : "\(Format.bytes(model.selectedBytes)) is freed"))
                    .font(.system(size: 11))
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(Palette.checkFirst))
                    .lineLimit(1)
            }
        } trailing: {
            Button(model.isRemoving ? "Uninstalling…" : count == 0 ? "Uninstall" : "Uninstall \(count) \(count == 1 ? "Tool" : "Tools")") {
                Task { problem = await model.uninstallSelected() }
            }
            .primaryActionStyle()
            .disabled(count == 0 || model.isRemoving)
        }
    }

    private var selectable: [CommandLineTool] { model.tools.filter(model.canSelect) }

    private var selectionState: SelectAllBox<Text>.State {
        let count = model.selected.count
        return count == 0 ? .none : count == selectable.count ? .all : .some
    }

    private func toggleAll() {
        model.selected = selectionState == .all ? [] : Set(selectable.map(\.id))
    }
}

private struct ToolRow: View {
    let tool: CommandLineTool
    let selected: Bool
    let focused: Bool
    let first: Bool
    let toggle: () -> Void
    let focus: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(tool.name, isOn: Binding(get: { selected }, set: { _ in toggle() })).toggleStyle(.boardCheckboxBoxOnly)
                .disabled(!tool.neededBy.isEmpty)
            SymbolTile("terminal", color: tool.manager.color, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(tool.line).font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(tool.neededBy.isEmpty ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(Palette.checkFirst))
            }
            Spacer(minLength: 12)
            Text(Format.bytes(tool.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .rowDivider(!first && !focused)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: focus)
    }
}

/// The focused tool: what it is and how it goes.
private struct ToolPanel: View {
    let tool: CommandLineTool
    /// An AI tool's chats and settings, and whether they go with it.
    let data: AIToolData.Removal

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SymbolTile("terminal", color: tool.manager.color, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name).font(.system(size: 15, weight: .bold)).lineLimit(2)
                    Text(tool.manager.kind).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                }
            }
            if let summary = tool.summary {
                Text(summary).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            Text("How it goes").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.7)).padding(.top, 18)
                .padding(.bottom, 6)
            ForEach(checks, id: \.self) { check in
                HStack(spacing: 8) {
                    Image(systemName: check.ok ? "checkmark" : "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(check.ok ? Palette.safe : Palette.checkFirst)
                    Text(check.text).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.85))
                }
                .padding(.vertical, 3)
            }
            Spacer(minLength: 0)
            if let folder = tool.folder { Button("Show in Finder") { revealInFinder([folder.path]) }.secondaryActionStyle() }
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private struct Check: Hashable {
        let text: String
        let ok: Bool
    }

    private var checks: [Check] {
        var list = [Check(text: "Removed with \(tool.manager.rawValue)’s own uninstall", ok: true)]
        if let first = tool.neededBy.first {
            let others = tool.neededBy.count - 1
            list.append(Check(text: others > 0 ? "\(first) and \(others) more need it" : "\(first) needs it", ok: false))
        } else {
            list.append(Check(text: "Nothing else you installed needs it", ok: true))
        }
        if tool.runsInBackground { list.append(Check(text: "Its background service stops first", ok: true)) }
        if tool.manager == .homebrew { list.append(Check(text: "Libraries nothing else needs go too", ok: true)) }
        if let kept = data.keptBecause {
            list.append(Check(text: "Its chats and settings stay: \(kept)", ok: true))
        } else if !data.folders.isEmpty {
            let places = data.folders.map { displayPath($0.path) }.joined(separator: " and ")
            list.append(Check(text: "Its chats and settings in \(places) go to the Trash", ok: true))
        }
        return list
    }
}

extension CommandLineTool {
    /// The row's second line: what keeps it, what it does in the background, or its version.
    var line: String {
        if let first = neededBy.first {
            return neededBy.count > 1 ? "Needed by \(first) and \(neededBy.count - 1) more" : "Needed by \(first)"
        }
        if runsInBackground { return "Runs in the background" }
        return version.map { "Version \($0)" } ?? manager.kind
    }
}

extension CommandLineTool.Manager {
    var kind: String {
        switch self {
        case .homebrew: "Homebrew formula"
        case .npm: "npm package"
        case .pipx: "pipx package"
        case .uv: "uv tool"
        }
    }

    var color: Color {
        switch self {
        case .homebrew: Color(red: 1, green: 0.70, blue: 0.25)
        case .npm: Color(red: 0.37, green: 0.83, blue: 0.48)
        case .pipx: Color(red: 0.35, green: 0.64, blue: 1)
        case .uv: Color(red: 0.77, green: 0.55, blue: 1)
        }
    }
}
