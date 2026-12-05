import Foundation
import TestSupport
import Testing

@testable import FolderNotes

@Suite struct FolderCatalogTests {
    private let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

    private func catalog() throws -> FolderCatalog {
        let files = FolderCatalog.Files(
            apps: """
                apps:
                  "Grammarly Desktop":
                    - "~/Library/Caches/com.grammarly.ProjectLlama"
                    - "~/Library/Preferences/com.grammarly.ProjectLlama.plist"
                    - "~/Library/HTTPStorages/com.grammarly.ProjectLlama.binarycookies"
                    - "~/Library/Application Support/Grammarly"
                    - "~/.grammarly"
                    - "/Library/LaunchDaemons/com.grammarly.helper.plist"
                only-copy:
                  - "~/Library/Application Support/Grammarly"
                extensions:
                  "Safari":
                    - "~/Library/Containers/com.apple.Safari.SandboxBroker"
                """,
            macos: """
                features:
                  "Siri":
                    - "~/Library/Caches/com.apple.siri.media"
                    - "~/Library/Containers/com.apple.siri.context"
                components:
                  - "~/Library/HTTPStorages/com.apple.akd"
                """,
            folders: """
                folders:
                  "~/.ssh": "SSH keys and known servers"
                """,
            bundles: """
                bundles:
                  "com.grammarly.projectllama": "Grammarly Desktop"
                  "com.tinyspeck.slackmacgap": "Slack"
                teams:
                  "EQHXZ8M8AV": {name: "Google", vendor: true}
                  "88L2Q4487U": {name: "WeCom", vendor: false}
                """)
        return try FolderCatalog(files: files, home: home)
    }

    private func title(_ path: String) throws -> String? {
        try catalog().entry(for: home.path + "/" + path)?.title
    }

    @Test func anAppsFolderIsNamedForItsAppInThePlacesWords() throws {
        #expect(try title("Library/Caches/com.grammarly.ProjectLlama") == "Grammarly Desktop caches")
        #expect(try title("Library/Preferences/com.grammarly.ProjectLlama.plist") == "Grammarly Desktop settings")
        #expect(try title("Library/HTTPStorages/com.grammarly.ProjectLlama.binarycookies") == "Grammarly Desktop cookies")
        #expect(try title(".grammarly") == "Grammarly Desktop settings and data")
        #expect(
            try catalog().entry(for: "/Library/LaunchDaemons/com.grammarly.helper.plist")?.title
                == "Grammarly Desktop system background task")
        #expect(try catalog().entry(for: home.path + "/Library/Caches/com.grammarly.ProjectLlama")?.app == "Grammarly Desktop")
    }

    @Test func dataThatMayBeTheOnlyCopySaysSo() throws {
        #expect(try title("Library/Application Support/Grammarly") == "Grammarly Desktop data, it may be the only copy")
    }

    @Test func macOSPartsAndExtensionsHaveTheirOwnWords() throws {
        #expect(try title("Library/Caches/com.apple.siri.media") == "macOS Siri cache")
        #expect(try title("Library/Containers/com.apple.siri.context") == "macOS Siri data")
        #expect(try title("Library/HTTPStorages/com.apple.akd") == "macOS network data")
        #expect(try title("Library/Containers/com.apple.Safari.SandboxBroker") == "Safari extension data")
        #expect(try catalog().entry(for: home.path + "/Library/Containers/com.apple.siri.context")?.app == nil)
    }

    @Test func aHandWrittenLineWinsAndCaseAndFormDoNotMatter() throws {
        #expect(try title(".ssh") == "SSH keys and known servers")
        #expect(try title("library/caches/COM.GRAMMARLY.projectllama") == "Grammarly Desktop caches")
        #expect(try title("Library/Caches/com.example.unknown") == nil)
        #expect(try title("Library/Caches") == nil)
    }

    @Test func updateDownloadsAndVendorGroupsAreKnownByShape() throws {
        #expect(try title("Library/Caches/com.tinyspeck.slackmacgap.ShipIt") == "Slack update downloads")
        #expect(try title("Library/Caches/com.example.thing.ShipIt") == "Downloaded app updates")
        #expect(try title("Library/Caches/com.example.thing-updater") == "Downloaded app updates")
        #expect(try title("Library/Group Containers/EQHXZ8M8AV.group.com.google.common") == "Data Google apps share")
        #expect(try title("Library/Group Containers/88L2Q4487U.com.tencent.WeWorkMac") == nil, "WeCom's own group is named by owner")
    }

    @Test func bundleIdsAndTeamsNameAppsThatAreNotInstalled() throws {
        let catalog = try catalog()
        #expect(catalog.appName(bundleID: "com.TinySpeck.slackmacgap") == "Slack")
        #expect(catalog.appName(bundleID: "com.tinyspeck.slackmacgap-setapp") == "Slack", "Setapp's copies")
        #expect(catalog.appName(bundleID: "com.example.nothing") == nil)
        #expect(catalog.teamNames == ["88L2Q4487U": "WeCom"], "a vendor team is no one app")
    }

    @Test func aMistakeInAFileSaysWhichFile() throws {
        let broken = FolderCatalog.Files(
            apps: "apps: [", macos: "features: {}\ncomponents: []", folders: "folders: {}", bundles: "bundles: {}")
        #expect(throws: FolderCatalog.Problem.self) { try FolderCatalog(files: broken, home: home) }
        do {
            _ = try FolderCatalog(files: broken, home: home)
        } catch {
            #expect("\(error)".contains("apps.yaml"))
        }
        let relative = FolderCatalog.Files(
            apps: "apps: {}", macos: "features: {}\ncomponents: []", folders: "folders:\n  \"Library\": \"x\"", bundles: "bundles: {}")
        #expect(throws: FolderCatalog.Problem.self) { try FolderCatalog(files: relative, home: home) }
        let repeated = FolderCatalog.Files(
            apps: "apps: {}", macos: "features: {}\ncomponents: []", folders: "folders:\n  \"~/Music\": \"Music\"", bundles: "bundles: {}")
        #expect(throws: FolderCatalog.Problem.self) { try FolderCatalog(files: repeated, home: home) }
    }

    @Test func theShippedCatalogLoadsQuicklyAndCoversThousandsOfPaths() throws {
        var dir = URL(fileURLWithPath: #filePath)
        while !FileManager.default.fileExists(atPath: dir.appendingPathComponent("Package.swift").path) { dir.deleteLastPathComponent() }
        let start = Date()
        let catalog = try FolderCatalog.load(folder: dir.appendingPathComponent("notes/catalog"), home: home)
        let elapsed = Date().timeIntervalSince(start)
        #expect(catalog.count > 5_700, "every path with an owner or a line")
        #expect(catalog.bundleCount > 5_700)
        #expect(elapsed < 1.5, "\(elapsed) s")
        #expect(catalog.entry(for: home.path + "/Library/pnpm")?.title == nil, "notes/developer has its own note for it")
        #expect(catalog.entry(for: "/private/var/folders")?.title != nil)
    }

    @Test func theCatalogFolderIsNotReadAsNotes() throws {
        let dir = try TempDir()
        try dir.write("notes/apps/caches.yaml", "path: ~/Library/Caches/*\ntitle: App caches\nnote: x\nremoval: rebuilt\n")
        try dir.write("notes/catalog/apps.yaml", "apps: {}\n")
        let result = NotesLoader.load(folder: dir.path("notes"))
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(result.notes.count == 1)
    }
}

@Suite struct KnownOwnerTests {
    @Test func aFolderOfAKnownAppThatIsNotInstalledIsNamed() {
        let known = ["com.grammarly.projectllama": "Grammarly Desktop"]
        let sandbox = FolderOwners.owner(
            of: "com.grammarly.ProjectLlama", appName: { _ in nil }, teams: [:], knownName: { known[$0.lowercased()] })
        #expect(sandbox == .notInstalled("Grammarly Desktop"))
        let cache = FolderOwners.owner(
            of: "com.grammarly.ProjectLlama", appName: { _ in nil }, teams: [:], onlyApps: false, knownName: { known[$0.lowercased()] })
        #expect(cache == .app("Grammarly Desktop"), "a cache of a known app is named, as it may be any tool's place")
        let installed = FolderOwners.owner(
            of: "com.grammarly.ProjectLlama", appName: { _ in "Grammarly" }, teams: [:], knownName: { known[$0.lowercased()] })
        #expect(installed == .app("Grammarly"), "the installed app's own name comes first")
    }

    @Test func theTitleNamesTheAppThatIsGone() {
        let note = FolderNote(
            path: "~/Library/Containers/*", title: "App container", note: "x", removal: .appReset, manage: nil, ownerFromName: true,
            file: URL(fileURLWithPath: "/x"))
        #expect(note.title(owner: .notInstalled("Grammarly Desktop")) == "Left by Grammarly Desktop, which is not installed")
        #expect(note.title(owner: .notInstalled(nil)) == "Left by an app that is not installed")
    }
}
