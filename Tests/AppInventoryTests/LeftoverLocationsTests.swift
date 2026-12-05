import Foundation
import TestSupport
import Testing

@testable import AppInventory

@Suite struct LeftoverLocationsTests {
    private let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/app-leftovers.yaml")

    /// Each entry's examples, alone in a fresh home and system root: what it finds is found, what it leaves is not.
    @Test func everyEntryFindsItsExamplesAndLeavesTheRest() throws {
        let locations = try LeftoverLocations.load(file)
        for (section, places) in [("home", locations.home), ("system", locations.system)] {
            for place in places {
                let root = try TempDir()
                let library = section == "home" ? "home/Library" : "system/Library"
                for path in place.finds + place.leaves { try root.write("\(library)/\(path)/x") }
                let inventory = AppInventory(
                    applicationFolders: [], home: root.path("home"), fullDiskAccess: true,
                    systemRoot: section == "system" ? root.path("system") : nil,
                    locations: LeftoverLocations(
                        home: section == "home" ? [place] : [], system: section == "system" ? [place] : [], plugIns: [],
                        browserProfiles: [:], chromiumWallets: [:], firefoxWallets: [:]))

                let found = inventory.leftovers(bundleID: "com.example.App", name: "Example")
                let names = Set(found.map { $0.url.path.replacingOccurrences(of: root.path(library).path + "/", with: "") })

                #expect(names == Set(place.finds), "\(section) \(place.folder) \(place.item ?? place.pattern ?? "")")
                #expect(found.allSatisfy { $0.kind == place.kind })
                #expect(found.allSatisfy { $0.checkFirst == (place.review || place.shared || place.byName) })
            }
        }
    }

    /// Each app-specific entry's examples, for an app with its first id: what it finds is found, as review.
    @Test func everyAppEntryFindsItsExamplesForItsAppsOnly() throws {
        let locations = try LeftoverLocations.load(file)
        #expect(locations.apps.contains { $0.ids.contains("com.microsoft.VSCode") })
        for entry in locations.apps {
            let root = try TempDir()
            for path in entry.finds + entry.leaves { try root.write("home/\(path)/x") }
            let inventory = AppInventory(
                applicationFolders: [], home: root.path("home"), fullDiskAccess: true,
                locations: LeftoverLocations(
                    home: [], system: [], plugIns: [], browserProfiles: [:], chromiumWallets: [:], firefoxWallets: [:], apps: [entry]))
            let id = try #require(entry.ids.first)
            let found = inventory.appSpecificLeftovers(bundleID: id, besides: [], others: [])
            let names = Set(found.map { $0.url.path.replacingOccurrences(of: root.path("home").path + "/", with: "") })
            #expect(names == Set(entry.finds), "\(id)")
            #expect(found.allSatisfy { $0.checkFirst && $0.match == .knownPlace && $0.kind == entry.kind })
            #expect(inventory.appSpecificLeftovers(bundleID: "com.example.Other", besides: [], others: []).isEmpty)
        }
    }

    @Test func theShippedFileLoadsAndNamesOnlyAllowedSystemFolders() throws {
        let locations = try LeftoverLocations.load(file)
        #expect(!locations.home.isEmpty && !locations.system.isEmpty && !locations.plugIns.isEmpty)
        #expect(locations.browserProfiles["com.google.Chrome"] == "Google/Chrome")
        #expect(locations.chromiumWallets["nkbihfbeogaeaoehlefnkodbefgpgknn"] == "MetaMask")
    }

    @Test func mistakesInTheFileAreRefusedWithWhere() throws {
        let good = try String(contentsOf: file, encoding: .utf8)
        func error(_ from: String, _ to: String) -> String? {
            do {
                _ = try LeftoverLocations.decode(good.replacingOccurrences(of: from, with: to))
                return nil
            } catch {
                return "\(error)"
            }
        }
        #expect(error("  - folder: LaunchDaemons", "  - folder: Extensions")?.contains("not a folder the app allows") == true)
        #expect(
            error("    kind: Unsaved documents", "    kind: Unsaved documents\n    colour: red")?.contains("unknown key colour") == true)
        #expect(error("pattern: '^{id}\\.sfl[234]$'", "pattern: '^{id}\\.sfl[234$'")?.contains("regular expression") == true)
        #expect(error("    item: \"{id}.savedState\"", "    item: \"state.savedState\"")?.contains("{id} or {name}") == true)
        #expect(error("  - Audio/Plug-Ins/HAL", "  - ../../etc")?.contains("plug-ins") == true)
        #expect(error("paths: [\"~/.docker\"]", "paths: [\"/etc\"]")?.contains("must start with ~/") == true)
    }
}
