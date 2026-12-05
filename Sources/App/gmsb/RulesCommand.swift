import ArgumentParser
import CleanEngine
import Foundation
import RuleFormat
import RuleTesting

struct RulesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "rules",
        abstract: "Check and test rules.",
        subcommands: [Lint.self, Test.self]
    )

    static func folder(_ path: String?) -> URL? {
        if let path { return CLIHome.folder(path) }
        return EngineConfig.locateBuiltInPacks()
    }

    struct Lint: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Validate rule files and folder layout.")

        @Argument(help: "Rule packs folder (default: the built-in rules).")
        var folder: String?

        @Option(help: "Also check a custom rules folder.")
        var custom: String?

        func run() throws {
            let result = RuleLoader.load(
                packs: RulesCommand.folder(folder),
                custom: custom.map { CLIHome.folder($0) }
            )
            if result.errors.isEmpty {
                print("\(result.rules.count) rules OK")
                return
            }
            for error in result.errors { print(error.description) }
            throw ExitCode.failure
        }
    }

    struct Test: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Run every rule's fixtures.")

        @Argument(help: "Rule packs folder (default: the built-in rules).")
        var folder: String?

        @Option(help: "Only test the rule with this id.")
        var rule: String?

        func run() throws {
            let loaded = RuleLoader.load(packs: RulesCommand.folder(folder), custom: nil)
            for error in loaded.errors { print("ERROR \(error.description)") }
            var failed = !loaded.errors.isEmpty
            var count = 0
            for item in loaded.rules where rule == nil || item.rule.id == rule {
                if item.fixtures.isEmpty {
                    print("FAIL \(item.rule.id): no fixtures")
                    failed = true
                }
                do {
                    for result in try FixtureRunner.run(item) {
                        count += 1
                        print(
                            "\(result.passed ? "PASS" : "FAIL") \(item.rule.id) · \(result.fixture.lastPathComponent) · \(result.description)"
                        )
                        for line in result.diff { print("     \(line)") }
                        if !result.passed { failed = true }
                    }
                } catch {
                    print("FAIL \(item.rule.id): \(error)")
                    failed = true
                }
            }
            print("\(count) fixtures run")
            if failed { throw ExitCode.failure }
        }
    }
}
