import ArgumentParser
import FolderNotes
import Foundation
import RuleFormat

/// `gmsb notes lint`: checks the folder notes Disk Map uses.
struct NotesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "notes", abstract: "Check folder notes.", subcommands: [Lint.self])

    struct Lint: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Validate every note file.")

        @Argument(help: "Notes folder (default: the built-in notes).")
        var folder: String?

        func run() throws {
            guard
                let url = folder.map({ CLIHome.folder($0) })
                    ?? NotesLoader.locateBuiltIn()
            else { throw ValidationError("No notes folder found.") }
            let result = NotesLoader.load(folder: url)
            for error in result.errors { print("error: \(error.description)") }
            let catalogFolder = url.appendingPathComponent("catalog", isDirectory: true)
            var catalog: FolderCatalog?
            if FileManager.default.fileExists(atPath: catalogFolder.path) {
                do {
                    catalog = try FolderCatalog.load(folder: catalogFolder, home: CLIHome.url)
                } catch {
                    print("error: catalog/\(error)")
                }
            }
            guard result.errors.isEmpty, catalog != nil || !FileManager.default.fileExists(atPath: catalogFolder.path) else {
                throw ExitCode.failure
            }
            print("\(result.notes.count) notes OK")
            if let catalog { print("\(catalog.count) catalog folders and \(catalog.bundleCount) app ids OK") }
        }
    }
}
