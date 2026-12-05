import CleanEngine
import DesignSystem
import Platform
import RuleFormat
import SwiftUI

/// What a scan found: the list by section on the left, the focused item on the right, and Clean at the bottom.
struct ResultsView: View {
    let model: CleanModel
    let copy: FlowCopy
    let onReview: (FindingGroup) -> Void
    var onOpenRule: (String) -> Void = { _ in }
    @State private var focusedID: String?
    @State private var problem: String?
    @State private var confirmsRemoval: OllamaModel?
    @Environment(\.hasFullDiskAccess) private var hasFullDiskAccess
    @AppStorage("dismissedAccessBanner") private var dismissedAccessBanner = false
    @State private var search = ""
    @State private var sort = Sort.largest
    @Environment(\.removalMode) private var removalMode

    enum Sort: String, CaseIterable, Identifiable {
        case largest = "Largest"
        case name = "Name"
        var id: Self { self }
    }

    private var focused: FindingGroup? { model.groups.first { $0.id == focusedID } ?? visible.first }

    var body: some View {
        if model.groups.isEmpty && model.managed.isEmpty && model.ageChoices.isEmpty {
            NothingToClean(copy: copy) { Task { await model.scan() } }
        } else {
            VStack(spacing: 0) {
                header.padding(.horizontal, 24).padding(.top, 8)
                HStack(alignment: .top, spacing: 16) {
                    list
                    if let focused {
                        ItemPanel(group: focused, look: focused.look(byTool: copy.byTool), neverClean: neverClean, openRule: onOpenRule)
                            .frame(width: 360)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 16)
                footer
            }
            .confirmationDialog(
                "Remove \(confirmsRemoval?.id ?? "")?", isPresented: .constant(confirmsRemoval != nil), presenting: confirmsRemoval
            ) { ollama in
                Button("Remove", role: .destructive) {
                    confirmsRemoval = nil
                    Task { if let why = await model.remove(ollama) { problem = why } }
                }
                Button("Cancel", role: .cancel) { confirmsRemoval = nil }
            } message: { _ in
                Text("Ollama removes it with its own command. ollama pull downloads it again.")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // AI Tools says what the tools use, including what they free themselves; Clean says what can come back.
            Text(Format.bytes(model.totalBytes + (copy.byTool ? model.manualBytes : 0))).font(.system(size: 26, weight: .bold))
                .monospacedDigit()
            Text(copy.resultSuffix(sections.count)).font(.system(size: 14)).foregroundStyle(.primary.opacity(0.7))
            Spacer()
            SearchField(copy.searchPrompt, text: $search).frame(width: 220)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                SelectAllBox(state: selectionState, action: toggleAll) {
                    Text(itemCount).font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                SelectMenu(recommended: model.selectSafe, all: model.selectAll, none: model.selectNone)
                SortMenu(selection: $sort)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            if let scope = model.scope {
                NoteBar(symbol: "folder.fill", text: "Only what is in \(displayPath(scope.path))") {
                    Button("Show All") { model.scope = nil }.buttonStyle(.link)
                }
            }
            if !hasFullDiskAccess && !dismissedAccessBanner {
                NoteBar(symbol: "lock.fill", text: "Mail, Messages and other apps’ data are skipped without Full Disk Access") {
                    Button("Allow…") { openFullDiskAccessSettings() }.buttonStyle(.link)
                    Button("Dismiss") { dismissedAccessBanner = true }.buttonStyle(.link)
                }
            }
            if let message = problem ?? model.problem {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.checkFirst)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: []) {
                    ForEach(sections, id: \.title) { section in
                        SectionHeading(title: section.title, bytes: section.bytes)
                        ForEach(section.groups) { group in
                            ResultRow(
                                group: group, look: group.look(byTool: copy.byTool), selected: model.isSelected(group),
                                focused: group.id == focused?.id,
                                onToggle: { model.toggle(group) }, onFocus: { focusedID = group.id }, onOpen: { onReview(group) })
                        }
                        if section.title == "Ollama" && !model.ollamaModels.isEmpty {
                            if !model.ollamaRunning {
                                Text("Open Ollama to remove models").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.bottom, 8)
                            }
                            ForEach(model.ollamaModels) { ollama in
                                OllamaModelRow(
                                    model: ollama, running: model.ollamaRunning,
                                    look: .init(symbol: "sparkle", color: AITool.color("Ollama"), tool: "Ollama")
                                ) { confirmsRemoval = ollama }
                            }
                        }
                        ForEach(
                            section.managed.filter {
                                !(section.title == "Ollama" && !model.ollamaModels.isEmpty && $0.id == "ai.ollama.models")
                            }
                        ) { item in
                            ManagedRow(
                                item: item,
                                look: copy.byTool
                                    ? .init(symbol: "sparkle", color: AITool.color(section.title), tool: section.title)
                                    : .init(symbol: StorageColors.symbol(item.category), color: StorageColors.color(item.category)))
                        }
                        ForEach(section.ageChoices) { choice in
                            AgeChoiceRow(
                                choice: choice,
                                look: copy.byTool
                                    ? .init(symbol: "sparkle", color: AITool.color(section.title), tool: section.title)
                                    : .init(symbol: "clock", color: Palette.manual)
                            ) { days in Task { await model.chooseAge(for: choice.id, days: days) } }
                        }
                    }
                    let inUse = search.isEmpty ? model.inUse : []
                    if !inUse.isEmpty {
                        SectionHeading(title: "In use", bytes: inUse.reduce(0) { $0 + $1.bytes })
                        ForEach(inUse) { item in
                            InUseRow(item: item, look: inUseLook(item)) {
                                Task { if let name = await model.quit(item) { problem = "\(name) did not quit, so its cache stays" } }
                            }
                        }
                    }
                    if visible.isEmpty && visibleManaged.isEmpty {
                        Text("No results match “\(search)”")
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.7))
                            .padding(.top, 40)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func inUseLook(_ item: InUseItem) -> FindingGroup.Look {
        copy.byTool
            ? .init(symbol: "sparkle", color: AITool.color(AITool.name(forRuleID: item.id)), tool: AITool.name(forRuleID: item.id))
            : .init(symbol: StorageColors.symbol(item.category), color: StorageColors.color(item.category))
    }

    private var footer: some View {
        BottomBar {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(model.selectedCount) \(model.selectedCount == 1 ? "item" : "items") selected").fontWeight(.semibold)
                if let outcome = removalOutcome {
                    Text(outcome).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
                }
                if model.groups.contains(where: { $0.needsPassword && $0.findings.contains { model.selected.contains($0.id) } }) {
                    Text("macOS asks for your password once, for system items").font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.7))
                }
            }
        } trailing: {
            Button(model.isRemoving ? "Cleaning…" : "Clean \(model.selectedCount) \(model.selectedCount == 1 ? "Item" : "Items")") {
                Task { await model.remove(mode: removalMode) }
            }
            .primaryActionStyle()
            .keyboardShortcut(.defaultAction)
            .disabled(model.selectedCount == 0 || model.isRemoving)
        }
    }

    /// Where the selection goes: Safe items follow the setting, Review items always go to the Trash.
    private var removalOutcome: String? {
        let chosen = model.groups.flatMap { group in
            group.findings.filter { model.selected.contains($0.id) }.map { (group.safety, $0.bytes) }
        }
        let safe = chosen.filter { $0.0 == .safe }.reduce(0) { $0 + $1.1 }
        let review = chosen.filter { $0.0 != .safe }.reduce(0) { $0 + $1.1 }
        let deleted = removalMode == .delete ? safe : 0
        let trashed = removalMode == .delete ? review : safe + review
        switch (deleted > 0, trashed > 0) {
        case (true, true): return "\(Format.bytes(deleted)) is deleted and \(Format.bytes(trashed)) goes to the Trash"
        case (true, false): return "\(Format.bytes(deleted)) is deleted"
        case (false, true): return "\(Format.bytes(trashed)) goes to the Trash"
        case (false, false): return nil
        }
    }

    private var itemCount: String {
        let count = model.groups.count + model.managed.count
        return "\(count) \(count == 1 ? "item" : "items")"
    }

    private var selectionState: SelectAllBox<Text>.State {
        let all = model.groups.flatMap(\.findings).count
        let chosen = model.selectedCount
        return chosen == 0 ? .none : chosen == all ? .all : .some
    }

    private func toggleAll() {
        if selectionState == .all { model.selectNone() } else { model.selectAll() }
    }

    private func neverClean(_ group: FindingGroup) {
        do {
            try model.neverClean(group)
            problem = nil
        } catch {
            problem = "Could not update the Never Clean list: \(error.localizedDescription)"
        }
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    private var visible: [FindingGroup] {
        let shown = model.groups.filter { matches($0.title) || matches($0.location) }
        switch sort {
        case .largest: return shown
        case .name: return shown.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private var visibleManaged: [ManagedItem] { model.managed.filter { matches($0.name) } }

    struct Section {
        let title: String
        let groups: [FindingGroup]
        /// Space its own app frees sits in its section too: by tool on AI Tools, by category on Clean.
        let managed: [ManagedItem]
        /// Rules waiting for the person to pick an age.
        var ageChoices: [AgeChoice] = []
        var bytes: Int64 { groups.reduce(0) { $0 + $1.bytes } + managed.reduce(0) { $0 + $1.bytes } }
    }

    /// The visible groups under their sections: by category on Clean, by tool on AI Tools. Sections are ordered by size
    /// when sorting by size, by name otherwise.
    private var sections: [Section] {
        let groups = Dictionary(grouping: visible) { copy.byTool ? AITool.name(forRuleID: $0.id) : $0.category.title }
        let managed = Dictionary(grouping: visibleManaged) { copy.byTool ? AITool.name(forRuleID: $0.id) : $0.category.title }
        let choices = Dictionary(grouping: model.ageChoices.filter { matches($0.name) }) {
            copy.byTool ? AITool.name(forRuleID: $0.id) : "Choose an age"
        }
        let sections = Set(groups.keys).union(managed.keys).union(choices.keys).map {
            Section(title: $0, groups: groups[$0] ?? [], managed: managed[$0] ?? [], ageChoices: choices[$0] ?? [])
        }
        switch sort {
        case .largest: return sections.sorted { $0.bytes > $1.bytes }
        case .name: return sections.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

/// A one-line note above the results, with its actions at the end.
private struct NoteBar<Actions: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.7)).accessibilityHidden(true)
            Text(text).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            actions
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}
