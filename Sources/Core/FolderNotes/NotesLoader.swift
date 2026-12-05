public import Foundation
import Platform
public import RuleFormat

/// Loads every `notes/<area>/<slug>.yaml`, but not the catalog in `notes/catalog/`. One bad file is reported and never
/// hides the others.
public enum NotesLoader {
    public struct Result: Sendable {
        public let notes: [FolderNote]
        public let errors: [RuleError]
    }

    static let keys: Set<String> = ["path", "title", "note", "removal", "manage", "owner", "named", "only-apps"]

    public static func load(folder: URL) -> Result {
        var notes: [FolderNote] = []
        var errors: [RuleError] = []
        let catalog = folder.appendingPathComponent("catalog", isDirectory: true).standardizedFileURL
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "yaml" && !$0.standardizedFileURL.path.hasPrefix(catalog.path + "/") }
            .sorted { $0.path < $1.path }
        for file in files {
            do {
                notes.append(try decode(String(contentsOf: file, encoding: .utf8), file: file))
            } catch let error as RuleError {
                errors.append(error)
            } catch {
                errors.append(RuleError(file: file, message: "cannot read: \(error.localizedDescription)"))
            }
        }
        return Result(notes: notes, errors: errors)
    }

    static func decode(_ yaml: String, file: URL) throws -> FolderNote {
        let fail = { (message: String) in RuleError(file: file, message: message) }
        guard let map = try? SafeYAML.load(yaml: yaml) as? [String: Any] else { throw fail("a note is a YAML map") }
        if let unknown = Set(map.keys).subtracting(keys).min() { throw fail("unknown key \"\(unknown)\"") }
        func text(_ key: String) throws -> String {
            guard let value = map[key] as? String, !value.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw fail("\"\(key)\" is required and must be text")
            }
            return value
        }
        let path = try text("path")
        guard path.hasPrefix("~/") || path.hasPrefix("/") else { throw fail("\"path\" starts with ~/ or /") }
        guard let removal = FolderNote.Removal(rawValue: try text("removal")) else {
            throw fail("\"removal\" must be one of \(FolderNote.Removal.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let manage = map["manage"] as? String
        if removal == .managed && manage == nil { throw fail("a managed note says the tool's command in \"manage\"") }
        if let owner = map["owner"], owner as? String != "from-name" { throw fail("\"owner\" can only be from-name") }
        var named: String?
        if map["named"] != nil {
            named = try text("named")
            guard named?.contains("{name}") == true, map["owner"] != nil else {
                throw fail("\"named\" says {name} and goes with owner: from-name")
            }
        }
        let title = try text("title")
        if title.caseInsensitiveCompare((path as NSString).lastPathComponent) == .orderedSame {
            throw fail("\"title\" only repeats the folder's name, which Disk Map already shows; say what is in it")
        }
        var note = FolderNote(
            path: path, title: title, note: try text("note"), removal: removal, manage: manage,
            ownerFromName: map["owner"] != nil, file: file)
        note.named = named
        note.onlyApps = map["only-apps"] as? Bool ?? false
        if note.onlyApps && !note.ownerFromName { throw fail("\"only-apps\" goes with owner: from-name") }
        return note
    }
}

extension NotesLoader {
    /// `GMSB_NOTES`, then a `notes` folder in the app bundle or beside the CLI install, then the repo checkout.
    public static func locateBuiltIn(executable: URL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()) -> URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["GMSB_NOTES"], !env.isEmpty { return URL(fileURLWithPath: env, isDirectory: true) }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("notes", isDirectory: true), fm.fileExists(atPath: bundled.path) {
            return bundled
        }
        let share = executable.deletingLastPathComponent().appendingPathComponent("../share/givemyspaceback/notes").standardizedFileURL
        if fm.fileExists(atPath: share.path) { return share }
        // Run from the package, like `swift test` or `swift run gmsb`: the checkout is the current folder.
        let current = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        if fm.fileExists(atPath: current.appendingPathComponent("Package.swift").path),
            fm.fileExists(atPath: current.appendingPathComponent("notes").path)
        {
            return current.appendingPathComponent("notes", isDirectory: true)
        }
        var dir = executable.deletingLastPathComponent()
        for _ in 0..<8 {
            let notes = dir.appendingPathComponent("notes", isDirectory: true)
            if fm.fileExists(atPath: dir.appendingPathComponent("Package.swift").path), fm.fileExists(atPath: notes.path) { return notes }
            dir.deleteLastPathComponent()
        }
        return nil
    }
}
