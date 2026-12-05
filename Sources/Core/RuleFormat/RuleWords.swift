extension GuardSpec {
    /// When the rule leaves an item alone, for a list under "Never removes".
    public var neverRemovesWhen: String {
        switch self {
        case .gitTracked: "When git tracks any of its files"
        case .inUse: "When a program is working in the project"
        case .runningFrom: "While a program runs from it"
        case .ownerRunning: "While the app it belongs to is running"
        case .openedWithin(let duration): "When anything in the project changed in the last \(duration.spoken)"
        case .appRunning: "While its app is running"
        case .uncommittedChanges: "When it has uncommitted work"
        case .uniqueCommits: "When it has commits that are only there"
        case .worktreeLocked: "When git has it locked"
        case .submodules: "When it has submodules set up"
        case .linkedFrom: "When a command points into it"
        }
    }
}

extension FindSpec {
    /// Where the rule looks, one line per place: a path, or a folder name next to a project's marker files.
    public var places: [String] {
        switch self {
        case .paths(let paths): paths
        case .directory(let name, let markers): ["\(name) next to \(markers.joined(separator: " or "))"]
        case .projectPaths(let globs): globs.map { "\($0) in your projects" }
        case .tagged(let file): ["Folders marked with \(file) in your projects"]
        }
    }
}
