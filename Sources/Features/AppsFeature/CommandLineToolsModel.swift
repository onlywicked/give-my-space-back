public import AppInventory
import Foundation
public import Observation

/// Command line tools: what Homebrew, pipx and uv installed for the person, and uninstalling them.
@MainActor @Observable
public final class CommandLineToolsModel {
    public enum Sort: String, CaseIterable, Identifiable, Sendable {
        case largest = "Largest"
        case name = "Name"
        public var id: Self { self }
    }

    public private(set) var tools: [CommandLineTool] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    /// The last listing was stopped before it finished.
    public private(set) var stopped = false
    private var generation = 0
    public private(set) var isRemoving = false
    public var selected: Set<String> = []
    public var search = ""
    public var sort = Sort.largest
    let source: CommandLineTools

    public init(source: CommandLineTools = .standard()) { self.source = source }

    public func load() async {
        guard !isLoading else { return }
        generation += 1
        let mine = generation
        isLoading = true
        stopped = false
        let source = source
        let found = await Task.detached { source.list() }.value
        guard mine == generation else { return }
        tools = found
        let ids = Set(tools.map(\.id))
        selected.formIntersection(ids)
        isLoading = false
        hasLoaded = true
    }

    /// Stops listing. Homebrew, npm, pipx and uv answer in a few seconds, so what they say after is dropped.
    public func stop() {
        generation += 1
        isLoading = false
        stopped = true
    }

    /// Matching the search, in the chosen order, one manager after another.
    public var visible: [CommandLineTool] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = query.isEmpty ? tools : tools.filter { $0.name.lowercased().contains(query) }
        return matching.sorted {
            switch sort {
            case .largest: $0.bytes > $1.bytes
            case .name: $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }

    /// A tool another installed tool needs cannot be ticked.
    public func canSelect(_ tool: CommandLineTool) -> Bool { tool.neededBy.isEmpty }

    public func toggle(_ tool: CommandLineTool) {
        guard canSelect(tool) else { return }
        if selected.contains(tool.id) { selected.remove(tool.id) } else { selected.insert(tool.id) }
    }

    public var selectedBytes: Int64 { tools.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

    /// Uninstalls the ticked tools and lists them again. Returns why the first refused one stayed, or nil.
    public func uninstallSelected() async -> String? {
        let chosen = tools.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return nil }
        isRemoving = true
        let source = source
        let failures = await Task.detached { source.uninstall(chosen) }.value
        isRemoving = false
        selected = []
        await load()
        return failures.first.map { "\($0.name) stayed: \($0.reason)" }
    }
}
