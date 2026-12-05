import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

@MainActor @Suite struct AppUpdatesModelTests {
    private func model() throws -> (TempDir, AppUpdatesModel, LockedArray<String?>) {
        let root = try TempDir()
        for (name, version) in [("IINA", "1.4.4"), ("Keka", "1.6.7")] {
            try root.mkdir("Applications/\(name).app/Contents")
            let info: [String: Any] = ["CFBundleIdentifier": "com.example.\(name.lowercased())", "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: root.path("Applications/\(name).app/Contents/Info.plist"))
        }
        let info = """
            {"casks": [
              {"token": "iina", "version": "1.5.1", "artifacts": [{"app": ["IINA.app"]}]},
              {"token": "keka", "version": "1.6.8", "artifacts": [{"app": ["Keka.app"]}]}
            ]}
            """
        let upgraded = LockedArray<String?>([nil])
        let source = AppUpdates(
            applicationFolders: [root.path("Applications")], locate: { _ in "/b/brew" },
            run: { command in
                if command.contains("upgrade") {
                    upgraded.set(0, command.last)
                    return (0, "")
                }
                return command.contains("info") ? (0, info) : (0, "")
            }, fetch: { _ in nil })
        let defaults = try #require(UserDefaults(suiteName: "gmsb-test-\(UUID().uuidString)"))
        return (root, AppUpdatesModel(source: source, defaults: defaults, running: { [] }), upgraded)
    }

    @Test func listsUpdatesWithHomebrewOnesTicked() async throws {
        let (root, model, _) = try model()
        await model.load()
        #expect(model.updates.map(\.name) == ["IINA", "Keka"])
        #expect(model.selected.count == 2)
        withExtendedLifetime(root) {}
    }

    @Test func aSkippedVersionStaysHiddenUntilANewerOneComes() async throws {
        let (root, model, _) = try model()
        await model.load()
        let keka = try #require(model.updates.first { $0.name == "Keka" })
        model.skip(keka)
        #expect(model.updates.map(\.name) == ["IINA"])
        await model.load()
        #expect(model.updates.map(\.name) == ["IINA"], "1.6.8 stays skipped")
        withExtendedLifetime(root) {}
    }

    @Test func updatingRunsHomebrewForEachTickedApp() async throws {
        let (root, model, upgraded) = try model()
        await model.load()
        model.selected = [try #require(model.updates.first { $0.name == "Keka" }).id]
        let problem = await model.updateSelected()
        #expect(problem == nil)
        #expect(upgraded.values == ["keka"])
        withExtendedLifetime(root) {}
    }
}
