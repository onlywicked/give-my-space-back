import ArgumentParser
import CleanEngine

/// `gmsb protect`: the Never Clean list that scans and removals skip.
struct ProtectCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "protect",
        abstract: "Keep folders, names or whole rules out of every scan and removal.",
        subcommands: [Add.self, Remove.self, List.self]
    )

    struct Target: ParsableArguments {
        @Option(help: "A folder or file, and everything in it, like ~/code/archive.")
        var path: String?

        @Option(help: "Any item with this exact name, like node_modules.")
        var name: String?

        @Option(help: "Every finding of this rule id.")
        var rule: String?

        func entry() throws -> ProtectedItems.Entry {
            switch (path, name, rule) {
            case (let value?, nil, nil): return .path(value)
            case (nil, let value?, nil): return .name(value)
            case (nil, nil, let value?): return .rule(value)
            default: throw ValidationError("Give exactly one of --path, --name or --rule.")
            }
        }
    }

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add an entry to the Never Clean list.")
        @OptionGroup var target: Target

        func run() throws {
            let config = CLIHome.config
            let entry = try target.entry()
            try ProtectedItems.modify(at: config.protectedURL, home: config.home) { items in
                if !items.entries.contains(entry) { items.entries.append(entry) }
            }
            print("Never clean \(ProtectCommand.describe(entry))")
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Allow an entry to be cleaned again.")
        @OptionGroup var target: Target

        func run() throws {
            let config = CLIHome.config
            let entry = try target.entry()
            guard try config.protectedItems().entries.contains(entry) else {
                throw ValidationError("\(ProtectCommand.describe(entry)) is not on the list.")
            }
            try ProtectedItems.modify(at: config.protectedURL, home: config.home) { $0.entries.removeAll { $0 == entry } }
            print("Allowed again: \(ProtectCommand.describe(entry))")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show the Never Clean list.")

        func run() throws {
            let items = try CLIHome.config.protectedItems()
            if items.entries.isEmpty { print("The Never Clean list is empty.") }
            for entry in items.entries { print(ProtectCommand.describe(entry)) }
        }
    }

    static func describe(_ entry: ProtectedItems.Entry) -> String {
        switch entry {
        case .path(let value): "path \(value)"
        case .name(let value): "name \(value)"
        case .rule(let value): "rule \(value)"
        }
    }
}
