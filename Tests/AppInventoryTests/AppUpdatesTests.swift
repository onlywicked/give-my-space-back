import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct AppUpdatesTests {
    private func app(_ relative: String, id: String, version: String, feed: String? = nil, in root: TempDir) throws {
        try root.mkdir("\(relative)/Contents")
        var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": "1"]
        if let feed { info["SUFeedURL"] = feed }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("\(relative)/Contents/Info.plist"))
    }

    @Test func versionsCompareByNumberNotByText() {
        #expect(AppVersion.isNewer("1.10", than: "1.9"))
        #expect(AppVersion.isNewer("1.5.1", than: "1.4.4"))
        #expect(!AppVersion.isNewer("1.6.7", than: "1.6.7"))
        #expect(!AppVersion.isNewer("1.6", than: "1.6.0"))
        #expect(!AppVersion.isNewer("158.0.8127.88", than: "158.0.8127.89"), "never a downgrade")
        #expect(AppVersion.isNewer("2026.2.2.11", than: "2024.1.2.13"))
    }

    @Test func homebrewAppsAreComparedWithTheCopyOnDiskNotHomebrewsRecord() throws {
        let root = try TempDir()
        try app("Applications/IINA.app", id: "com.colliderli.iina", version: "1.4.4", in: root)
        try app("Applications/Google Chrome.app", id: "com.google.Chrome", version: "158.0.8127.89", in: root)
        let info = """
            {"casks": [
              {"token": "iina", "version": "1.5.1", "installed": "1.3.5,141", "artifacts": [{"app": ["IINA.app"]}]},
              {"token": "google-chrome", "version": "158.0.8127.89", "installed": "153.0.8010.37", "artifacts": [{"app": ["Google Chrome.app"]}]},
              {"token": "gone", "version": "2.0", "installed": "1.0", "artifacts": [{"app": ["Gone.app"]}]}
            ]}
            """
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in "/b/brew" },
            run: { $0.contains("info") ? (0, info) : (0, "") }, fetch: { _ in nil })
        let found = updates.homebrew()
        #expect(found.map(\.name) == ["IINA"], "Chrome updated itself; Gone is not on disk")
        #expect(found.first?.installed == "1.4.4")
        #expect(found.first?.latest == "1.5.1")
        #expect(found.first?.source == .homebrew("iina"))
    }

    @Test func sparkleFeedsGiveTheNewestStableVersion() async throws {
        let root = try TempDir()
        try app("Applications/Transmission.app", id: "org.m0k.transmission", version: "4.0.5", feed: "https://example.com/t.xml", in: root)
        try app("Applications/Current.app", id: "com.example.current", version: "2.0", feed: "https://example.com/c.xml", in: root)
        let transmission = """
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
              <item><sparkle:channel>beta</sparkle:channel><enclosure sparkle:shortVersionString="4.1.0-beta.1" url="x"/></item>
              <item><enclosure sparkle:shortVersionString="4.0.6" sparkle:version="14714" url="x"/></item>
              <item><sparkle:shortVersionString>4.0.5</sparkle:shortVersionString></item>
            </channel></rss>
            """
        let current = #"<rss><channel><item><enclosure sparkle:shortVersionString="2.0" url="x"/></item></channel></rss>"#
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil },
            fetch: { url in Data((url.lastPathComponent == "t.xml" ? transmission : current).utf8) })
        let found = await updates.sparkle(skipping: [])
        #expect(found.map(\.name) == ["Transmission"])
        #expect(found.first?.latest == "4.0.6", "the beta channel is left out")
        #expect(found.first?.source == .updatesItself)
    }

    @Test func anAppHomebrewManagesIsNotAlsoListedFromItsFeed() async throws {
        let root = try TempDir()
        try app("Applications/Keka.app", id: "com.aone.keka", version: "1.6.7", feed: "https://example.com/k.xml", in: root)
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil },
            fetch: { _ in Data(#"<rss><channel><item><enclosure sparkle:shortVersionString="1.6.8" url="x"/></item></channel></rss>"#.utf8)
            })
        #expect(await updates.sparkle(skipping: [root.path("Applications/Keka.app")]).isEmpty)
    }

    @Test func appStoreAppsAreReadFromTheStoreAndOnlyItsMacVersionCounts() async throws {
        let root = try TempDir()
        try app("Applications/Bitwarden.app", id: "com.bitwarden.desktop", version: "2025.10.0", in: root)
        try root.write("Applications/Bitwarden.app/Contents/_MASReceipt/receipt", "r")
        try root.write("Applications/Bitwarden.app/Contents/Resources/app-update.yml", "provider: generic\nurl: https://example.com/d\n")
        try app("Applications/Flow.app", id: "design.yugen.Flow", version: "3.3.1", in: root)
        try root.write("Applications/Flow.app/Contents/_MASReceipt/receipt", "r")
        let asked = LockedArray<String>([])
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil },
            fetch: { url in
                asked.append(url.absoluteString)
                if url.absoluteString.contains("bundleId=com.bitwarden.desktop") {
                    return Data(
                        #"{"resultCount":1,"results":[{"kind":"mac-software","bundleId":"com.bitwarden.desktop","version":"2026.11.0","trackViewUrl":"https://apps.apple.com/app/id1352778147"}]}"#
                            .utf8)
                }
                if url.absoluteString.contains("bundleId=design.yugen.Flow") {
                    return Data(#"{"resultCount":1,"results":[{"kind":"software","bundleId":"design.yugen.Flow","version":"5.1.0"}]}"#.utf8)
                }
                return nil
            })

        let found = await updates.list()

        #expect(found.map(\.name) == ["Bitwarden"], "Flow's answer is its iPhone app")
        #expect(found.first?.latest == "2026.11.0")
        #expect(found.first?.source == .appStore(URL(string: "https://apps.apple.com/app/id1352778147")!))
        #expect(!asked.values.contains { $0.contains("example.com") }, "an App Store copy updates from the App Store, not its feed")
    }

    @Test func electronAppsAreReadFromTheFeedTheirUpdaterUses() async throws {
        let root = try TempDir()
        try app("Applications/T3 Code.app", id: "com.t3tools.t3code", version: "0.1.9", in: root)
        try root.write("Applications/T3 Code.app/Contents/Resources/app-update.yml", "owner: pingdotgg\nrepo: t3code\nprovider: github\n")
        try app("Applications/Tool.app", id: "com.example.tool", version: "2.0.0", in: root)
        try root.write("Applications/Tool.app/Contents/Resources/app-update.yml", "provider: generic\nurl: https://example.com/tool/\n")
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil },
            fetch: { url in
                switch url.absoluteString {
                case "https://github.com/pingdotgg/t3code/releases/latest/download/latest-mac.yml":
                    return Data("version: '0.1.13'\nfiles:\n  - url: T3.zip\n".utf8)
                case "https://example.com/tool/latest-mac.yml": return Data("version: 2.0.0\n".utf8)
                default: return nil
                }
            })

        let found = await updates.list()

        #expect(found.map(\.name) == ["T3 Code"])
        #expect(found.first?.latest == "0.1.13")
        #expect(found.first?.source == .updatesItself)
    }

    @Test func anAppWithoutAFeedOfItsOwnIsReadFromTheKnownFeeds() async throws {
        let root = try TempDir()
        try app("Applications/CotEditor.app", id: "com.coteditor.coteditor", version: "5.0.0", in: root)
        try app("Applications/Milanote.app", id: "com.milanote.app", version: "3.0.0", in: root)
        let appcast = """
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
            <sparkle:shortVersionString>5.1.0</sparkle:shortVersionString><sparkle:version>600</sparkle:version>
            </item></channel></rss>
            """
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in nil }, run: { _ in nil },
            fetch: { url in
                switch url.absoluteString {
                case "https://coteditor.com/appcast.xml": return Data(appcast.utf8)
                case "https://milanote-app-releases.s3.amazonaws.com/latest-mac.yml": return Data("version: 3.2.1\n".utf8)
                default: return nil
                }
            },
            knownFeeds: try UpdateFeeds.load(
                URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("data/update-feeds.yaml")))

        let found = await updates.list()

        #expect(found.map(\.name) == ["CotEditor", "Milanote"])
        #expect(found.map(\.latest) == ["5.1.0", "3.2.1"])
    }
}

@Suite struct MicrosoftAutoUpdateTests {
    private let config = """
        \u{1B}[2KChecking configuration...\u{1B}[2K<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>RegisteredApplications</key><dict>
        <key>APPS/Microsoft Teams.app</key><dict><key>Application ID</key><string>TEAMS21</string></dict>
        </dict></dict></plist>
        """

    private func app(_ root: TempDir, _ name: String, version: String) throws -> URL {
        let app = try root.mkdir("Applications/\(name).app/Contents").deletingLastPathComponent()
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.example.\(name)", "CFBundleShortVersionString": version], format: .xml, options: 0
        ).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    @Test func aMicrosoftAppAutoUpdateKnowsIsUpdatedByAutoUpdateAndOthersByHomebrew() throws {
        let root = try TempDir()
        let teams = try app(root, "Microsoft Teams", version: "24.1")
        let iina = try app(root, "IINA", version: "1.4")
        let ran = LockedArray<[String]>([])
        let config = self.config.replacingOccurrences(of: "APPS", with: root.path("Applications").path)
        let updates = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in "/b/brew" },
            run: { command in
                ran.append(command)
                if command.contains("--config") { return (0, config) }
                if command.contains("--install") {
                    try? PropertyListSerialization.data(
                        fromPropertyList: ["CFBundleIdentifier": "com.example.Teams", "CFBundleShortVersionString": "25.0"], format: .xml,
                        options: 0
                    ).write(to: teams.appendingPathComponent("Contents/Info.plist"))
                }
                return (0, "")
            }, fetch: { _ in nil }, autoUpdate: "/m/msupdate")

        let viaAutoUpdate = AppUpdate(
            app: teams, name: "Microsoft Teams", installed: "24.1", latest: "25.0", source: .homebrew("microsoft-teams"))
        let viaBrew = AppUpdate(app: iina, name: "IINA", installed: "1.4", latest: "1.5", source: .homebrew("iina"))
        #expect(updates.upgrade(viaAutoUpdate, running: []) == nil)
        #expect(updates.upgrade(viaBrew, running: []) == nil)

        #expect(ran.values.contains(["/m/msupdate", "--install", "--apps", "TEAMS21", "--wait", "1800"]))
        #expect(!ran.values.contains { $0.contains("microsoft-teams") }, "not through brew")
        #expect(ran.values.contains(["/b/brew", "upgrade", "--cask", "iina"]))
    }

    @Test func anUpdateThatHasNotLandedYetSaysAutoUpdateIsStillInstalling() throws {
        let root = try TempDir()
        let teams = try app(root, "Microsoft Teams", version: "24.1")
        let config = self.config.replacingOccurrences(of: "APPS", with: root.path("Applications").path)
        let updates = AppUpdates(
            applicationFolders: [], locate: { _ in "/b/brew" }, run: { $0.contains("--config") ? (0, config) : (0, "") },
            fetch: { _ in nil }, autoUpdate: "/m/msupdate")
        let update = AppUpdate(app: teams, name: "Microsoft Teams", installed: "24.1", latest: "25.0", source: .homebrew("microsoft-teams"))
        #expect(updates.upgrade(update, running: []) == "Microsoft AutoUpdate is still installing Microsoft Teams, check again later")
    }

    @Test func theConfigurationIsReadPastTheProgressLine() {
        #expect(MicrosoftAutoUpdate.registered(inConfig: config) == ["APPS/Microsoft Teams.app": "TEAMS21"])
        #expect(MicrosoftAutoUpdate.registered(inConfig: "XPC Connection to updater invalidated. Exiting.").isEmpty)
    }
}
