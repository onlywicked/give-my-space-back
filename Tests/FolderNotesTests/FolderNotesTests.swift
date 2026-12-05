import Foundation
import RuleFormat
import TestSupport
import Testing

@testable import FolderNotes

@Suite struct FolderNotesTests {
    private func notes(_ files: [String: String]) throws -> (TempDir, NotesLoader.Result) {
        let dir = try TempDir()
        for (path, yaml) in files { try dir.write("notes/\(path)", yaml) }
        return (dir, NotesLoader.load(folder: dir.path("notes")))
    }

    @Test func decodesANote() throws {
        let (_, result) = try notes([
            "ai/ollama-models.yaml": """
            path: ~/.ollama/models
            title: Ollama models
            note: Models Ollama downloaded. Ollama can download them again.
            removal: managed
            manage: ollama rm <model>
            """
        ])
        #expect(result.errors.isEmpty)
        let note = try #require(result.notes.first)
        #expect(note.title == "Ollama models")
        #expect(note.removal == .managed)
        #expect(note.manage == "ollama rm <model>")
    }

    @Test func rejectsUnknownKeysAndRemovalKinds() throws {
        let (_, result) = try notes([
            "a.yaml": "path: ~/x\ntitle: X\nnote: x\nremoval: delete-me\n",
            "b.yaml": "path: ~/y\ntitle: Y\nnote: y\nremoval: rebuilt\ncolour: red\n",
        ])
        #expect(result.notes.isEmpty)
        #expect(result.errors.count == 2)
        #expect(result.errors.contains { $0.message.contains("removal") })
        #expect(result.errors.contains { $0.message.contains("colour") })
    }

    @Test func mostSpecificNoteWinsAndStarIsOneSegment() throws {
        let (dir, result) = try notes([
            "caches.yaml":
                "path: ~/Library/Caches/*\ntitle: App caches\nnote: Caches apps make again.\nremoval: rebuilt\nowner: from-name\n",
            "homebrew.yaml":
                "path: ~/Library/Caches/Homebrew\ntitle: Homebrew downloads\nnote: Downloads Homebrew keeps.\nremoval: rebuilt\n",
        ])
        let index = FolderNotes(notes: result.notes, home: dir.url)
        #expect(index.match(path: dir.path("Library/Caches/Homebrew").path)?.title == "Homebrew downloads")
        #expect(index.match(path: dir.path("Library/Caches/com.apple.Safari").path)?.title == "App caches")
        #expect(index.match(path: dir.path("Library/Caches/com.apple.Safari/fsCachedData").path) == nil)
        #expect(index.match(path: dir.path("Library/Caches").path) == nil)
    }

    @Test func bundledNotesAllLoad() throws {
        var dir = URL(fileURLWithPath: #filePath)
        while !FileManager.default.fileExists(atPath: dir.appendingPathComponent("Package.swift").path) { dir.deleteLastPathComponent() }
        let result = NotesLoader.load(folder: dir.appendingPathComponent("notes"))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(result.notes.count >= 25)
    }

    @Test func onlyARealCommandIsOfferedToCopy() {
        #expect(FolderNote.command(from: "ollama rm <model>") == "ollama rm <model>")
        #expect(FolderNote.command(from: "/usr/bin/xcrun simctl delete unavailable") != nil)
        #expect(FolderNote.command(from: "Use the Apps tab") == nil, "an instruction is not a command")
        #expect(FolderNote.command(from: nil) == nil)
    }
}

@Suite struct NoteTitleTests {
    @Test func aTitleThatOnlyRepeatsTheFolderNameIsRefused() throws {
        let dir = try TempDir()
        try dir.write("notes/a.yaml", "path: ~/Documents\ntitle: Documents\nnote: x\nremoval: personal\n")
        try dir.write("notes/b.yaml", "path: ~/Library/Mail\ntitle: Your mail and attachments\nnote: x\nremoval: personal\n")
        let result = NotesLoader.load(folder: dir.path("notes"))
        #expect(result.notes.map(\.title) == ["Your mail and attachments"])
        #expect(result.errors.first?.message.contains("folder's name") == true)
    }
}
