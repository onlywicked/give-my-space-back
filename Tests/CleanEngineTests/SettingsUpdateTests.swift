import Foundation
import Platform
import TestSupport
import Testing

@testable import CleanEngine

@Suite struct SettingsUpdateTests {
    @Test func updateKeepsFieldsItDoesNotChange() throws {
        let home = try TempDir()
        let url = home.path("support/settings.json")
        try Settings(rulesOff: ["dev.node.node-modules"]).save(to: url)

        try Settings.update(at: url) { $0.removalMode = .delete }

        let saved = Settings.load(from: url)
        #expect(saved.removalMode == .delete)
        #expect(saved.rulesOff == ["dev.node.node-modules"])
    }

    @Test func protectedListChangesWaitForEachOther() throws {
        let home = try TempDir()
        let url = home.path("support/protected.json")
        try ProtectedItems.modify(at: url, home: home.url) { $0.entries.append(.name("node_modules")) }
        let lock = OperationLock(url: url.appendingPathExtension("lock"))

        let blocked = lock.run("another edit") {
            Result { try ProtectedItems.modify(at: url, home: home.url) { $0.entries.append(.name(".next")) } }
        }

        guard case .done(.failure) = blocked else {
            Issue.record("a second edit ran while the first held the list")
            return
        }
        try ProtectedItems.modify(at: url, home: home.url) { $0.entries.append(.name(".next")) }
        #expect(try ProtectedItems.load(from: url, home: home.url).entries == [.name("node_modules"), .name(".next")])
    }
}
