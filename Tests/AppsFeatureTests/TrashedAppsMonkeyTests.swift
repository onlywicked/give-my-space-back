import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

/// Random use of the apps found in the Trash: read the Trash again, tick, mute, clean the chosen leftovers, while apps
/// come and go. Nothing crashes, a muted app never shows, and nothing outside the fake home is touched.
@MainActor @Suite struct TrashedAppsMonkeyTests {
    private func trashApp(_ root: TempDir, _ name: String, id: String) throws {
        try root.mkdir("home/.Trash/\(name).app/Contents")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("home/.Trash/\(name).app/Contents/Info.plist"))
        try root.write("home/Library/Caches/\(id)/x", "c")
    }

    @Test func randomUseNeverCrashesOrReachesOutsideTheHome() async throws {
        var fuzz = Fuzz(seed: 47)
        for _ in 0..<max(3, Fuzz.rounds / 100) {
            let root = try TempDir()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", "p")
            try root.mkdir("home/Library/Application Support")
            try FileManager.default.createSymbolicLink(
                at: root.path("home/Library/Application Support/App0"), withDestinationURL: outside.path("keep"))
            let inventory = AppInventory(
                applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
                trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")))
            let defaults = try #require(UserDefaults(suiteName: "gmsb-test-\(UUID().uuidString)"))
            let model = TrashedAppsModel(inventory: inventory, defaults: defaults, state: { FixedSystemState() })
            for _ in 0..<60 {
                switch fuzz.int(0..<6) {
                case 0: _ = await model.refresh()
                case 1:
                    if let leftover = model.apps.randomElement(using: &fuzz)?.leftovers.randomElement(using: &fuzz) {
                        model.toggle(leftover)
                    }
                case 2: if let app = model.apps.randomElement(using: &fuzz) { model.mute(app) }
                case 3: await model.removeChosen()
                case 4:
                    let index = fuzz.int(0..<5)
                    try? trashApp(root, "App\(index)", id: "com.example.app\(index)")
                default:
                    // The person empties part of the Trash.
                    try? FileManager.default.removeItem(at: root.path("home/.Trash/App\(fuzz.int(0..<5)).app"))
                }
                #expect(model.apps.allSatisfy { !model.muted.contains($0.bundleID) }, "a muted app is never shown")
                #expect(model.chosenLeftovers.allSatisfy { chosen in model.apps.contains { $0.leftovers.contains(chosen) } })
            }
            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
        }
    }
}
