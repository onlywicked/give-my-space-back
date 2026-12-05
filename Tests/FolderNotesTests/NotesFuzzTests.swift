import Foundation
import TestSupport
import Testing

@testable import FolderNotes

/// Broken notes and catalog files never crash the loaders, and lookups of any path or name never crash.
@Suite struct NotesFuzzTests {
    private let notes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("notes")

    @Test func brokenNoteFilesAreRefusedWithoutCrashing() throws {
        let files = (FileManager.default.enumerator(at: notes, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "yaml" && !$0.path.contains("/catalog/") }
        let texts = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds {
            if let note = try? NotesLoader.decode(fuzz.mutate(fuzz.pick(texts)), file: URL(fileURLWithPath: "/n/x.yaml")) {
                #expect(note.path.hasPrefix("~/") || note.path.hasPrefix("/"))
            }
        }
    }

    @Test func brokenCatalogFilesAreRefusedWithoutCrashing() throws {
        let folder = notes.appendingPathComponent("catalog")
        let real = try FolderCatalog.Files(
            apps: String(contentsOf: folder.appendingPathComponent("apps.yaml"), encoding: .utf8),
            macos: String(contentsOf: folder.appendingPathComponent("macos.yaml"), encoding: .utf8),
            folders: String(contentsOf: folder.appendingPathComponent("folders.yaml"), encoding: .utf8),
            bundles: String(contentsOf: folder.appendingPathComponent("bundles.yaml"), encoding: .utf8))
        let home = URL(fileURLWithPath: "/Users/someone")
        var fuzz = Fuzz()
        // Whole catalog files are large, so a cut-down one is broken: the start of each, then random edits.
        func cut(_ text: String) -> String { String(text.prefix(4_000)) }
        for _ in 0..<max(20, Fuzz.rounds / 10) {
            var files = FolderCatalog.Files(
                apps: cut(real.apps), macos: cut(real.macos), folders: cut(real.folders), bundles: cut(real.bundles))
            switch fuzz.int(0..<4) {
            case 0: files.apps = fuzz.mutate(files.apps)
            case 1: files.macos = fuzz.mutate(files.macos)
            case 2: files.folders = fuzz.mutate(files.folders)
            default: files.bundles = fuzz.mutate(files.bundles)
            }
            _ = try? FolderCatalog(files: files, home: home)
        }
    }

    @Test func anyPathOrFolderNameIsLookedUpWithoutCrashing() throws {
        let home = URL(fileURLWithPath: "/Users/someone")
        let catalog = try #require(FolderCatalog.builtIn(home: home))
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds * 10 {
            _ = catalog.entry(for: fuzz.path(under: fuzz.bool() ? home.path : ""))
            let name = fuzz.string(maxPieces: 6)
            _ = catalog.appName(bundleID: name)
            _ = FolderOwners.owner(of: name, appName: { _ in nil }, teams: [:], knownName: { catalog.appName(bundleID: $0) })
        }
    }
}
