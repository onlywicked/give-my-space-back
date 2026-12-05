import ArgumentParser
import CleanEngine
import Foundation
import Platform

@main
struct GMSB: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "gmsb",
        abstract: "GiveMySpaceBack: find and remove reclaimable disk space with open rules.",
        version: "0.1.0",
        subcommands: [RulesCommand.self, ScanCommand.self, RemoveCommand.self, ProtectCommand.self, NotesCommand.self]
    )
}

struct RulesFolderOptions: ParsableArguments {
    @Option(name: .customLong("rules"), help: "Rule packs folder (default: the built-in rules).")
    var rules: String?

    @Option(name: .customLong("root"), help: "Project root to search (repeatable). Default: ~/code, ~/Developer, ~/Projects, ~/src.")
    var roots: [String] = []

    func config() -> EngineConfig {
        EngineConfig.standard(
            home: CLIHome.url, packs: rules.map(CLIHome.folder), roots: roots.isEmpty ? nil : roots.map(CLIHome.folder))
    }
}

/// The home the CLI works in: `HOME`, as for any command-line tool, else the current user's.
enum CLIHome {
    static var url: URL {
        if let home = ProcessInfo.processInfo.environment["HOME"], home.hasPrefix("/") {
            return URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// The configuration for that home.
    static var config: EngineConfig { EngineConfig.standard(home: url) }

    /// The Trash: macOS's own for the person's home, and the home's own `.Trash` for any other.
    static var trash: Trash {
        url == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL ? .system : .folder(url.appendingPathComponent(".Trash"))
    }

    /// A folder given on the command line, with `~` meaning that home.
    static func folder(_ text: String) -> URL {
        let expanded = text == "~" ? url.path : text.hasPrefix("~/") ? url.path + text.dropFirst(1) : text
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }
}

enum Output {
    static func json<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func printErr(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
