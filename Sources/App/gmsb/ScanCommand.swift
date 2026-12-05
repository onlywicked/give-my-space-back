public import ArgumentParser
import CleanEngine
import Foundation
import Platform
import RuleFormat

struct ScanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "scan", abstract: "Find reclaimable space. Changes nothing.")

    @OptionGroup var options: RulesFolderOptions

    @Option(name: .customLong("category"), help: "Only rules in this category (repeatable).")
    var categories: [String] = []

    @Flag(help: "Print findings as JSON.")
    var json = false

    func run() async throws {
        let config = options.config()
        var (rules, errors) = config.loadRules()
        for error in errors { Output.printErr("rule error: \(error.description)") }
        let settings = config.settings()
        rules = rules.filter { settings.isEnabled($0.rule) }
        if !categories.isEmpty {
            let wanted = Set(categories)
            rules = rules.filter { wanted.contains($0.rule.category.rawValue) }
        }
        let protected = try config.protectedItems()
        let findings = Finding.withoutOverlaps(
            await Scanner(rules: rules, matcher: config.matcher, state: LiveSystemState(), protected: protected).runToEnd(), rules: rules)
        try ScanCache.save(findings, roots: config.projectRoots, to: config.cacheURL)

        if json {
            try Output.json(findings)
            return
        }
        let removable = findings.filter { $0.keptReason == nil }
        for finding in findings {
            let status = finding.keptReason.map { "kept: \($0.explanation)" } ?? finding.safety.rawValue
            let size = Output.size(finding.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)
            print("\(finding.id)  \(size)  \(status.padding(toLength: 50, withPad: " ", startingAt: 0))  \(finding.path)")
        }
        let total = removable.reduce(0) { $0 + $1.bytes }
        print(
            "\n\(removable.count) items, \(Output.size(total)) can come back · \(findings.count - removable.count) kept · \(rules.count) rules"
        )
    }
}

struct RemoveCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "remove",
        abstract: "Move findings from the last scan to the Trash, or delete them."
    )

    @OptionGroup var options: RulesFolderOptions

    @Argument(help: "Finding ids from `gmsb scan`.")
    var ids: [String]

    @Option(
        help:
            "How Safe items go: trash or delete (default: your setting, which defaults to delete). Check-first items always go to the Trash."
    )
    var mode: RemovalMode?

    @Flag(help: "Show what would happen without changing anything.")
    var dryRun = false

    @Flag(help: "Print outcomes as JSON.")
    var json = false

    func run() throws {
        var config = options.config()
        let record = try? ScanCache.loadRecord(from: config.cacheURL)
        let cached = record?.findings ?? []
        // Re-match against the folders the scan searched, unless --root says otherwise.
        if options.roots.isEmpty, let roots = record?.projectRoots {
            config.projectRoots = roots.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        let wanted = Set(ids)
        let findings = cached.filter { wanted.contains($0.id) }
        let unknown = wanted.subtracting(findings.map(\.id))
        for id in unknown.sorted() { Output.printErr("unknown finding id \(id); run gmsb scan first") }

        let rules = config.loadRules().rules
        let protected = try config.protectedItems()
        let outcomes = Remover(
            rules: rules, matcher: config.matcher, state: LiveSystemState(), safety: config.safety, trash: CLIHome.trash,
            protected: protected
        )
        .remove(findings, mode: mode ?? config.settings().removalMode, dryRun: dryRun)

        if json {
            try Output.json(outcomes)
        } else {
            for outcome in outcomes {
                let what = outcome.status == .skipped ? "skipped (\(outcome.reason ?? ""))" : outcome.status.rawValue
                print("\(dryRun ? "would be " : "")\(what)  \(outcome.path)")
            }
            let freed = outcomes.reduce(0) { $0 + $1.bytesFreedNow }
            if freed > 0 { print("\(Output.size(freed)) freed") }
        }
        if RemoveExit.failed(outcomes: outcomes, unknownIDs: unknown) { throw ExitCode.failure }
    }
}

extension RemovalMode: ExpressibleByArgument {}
