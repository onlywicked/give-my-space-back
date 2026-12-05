import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct HomebrewCleanupTests {
    private let dryRun = """
        Would remove: /opt/homebrew/Cellar/glib/2.88.3 (501 files, 39.6MB)
        Would remove: /opt/homebrew/Cellar/pcre2/10.48 (245 files, 7.3MB)
        Would remove: /opt/homebrew/Caskroom/font-inter/4.0 (12 files, 3MB)
        Would remove: /Users/me/Library/Caches/Homebrew/bootsnap/dcd09 (736 files, 6.4MB)
        Would remove: /opt/homebrew/var/homebrew/tmp/.cellar/zstd (34 files, 2.7MB)
        Would remove (empty directory): /opt/homebrew/lib/gio/modules
        Would remove: /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.5_1 (1,707 files, 34.6MB)
        """

    @Test func readsOnlyOldVersionsOfInstalledFormulaeAndCasks() {
        let old = HomebrewCleanup.oldVersions(in: dryRun)
        #expect(old.map(\.name) == ["glib", "pcre2", "font-inter"], "downloads, temporary files and Homebrew's own Ruby are left")
        #expect(old.map(\.version) == ["2.88.3", "10.48", "4.0"])
        #expect(old[0].path == "/opt/homebrew/Cellar/glib/2.88.3")
        #expect(HomebrewCleanup.oldVersions(in: "Would remove: /usr/local/Cellar/x (1 files, 1KB)").isEmpty, "a keg needs a version")
    }

    @Test func checkCountsOldVersionsAndSaysWhenThereAreNone() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-old-homebrew-versions" })
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.homebrewDryRun = { self.dryRun }
        #expect(MaintenanceChecks.check(task, env) == .found("3 old versions"))
        env.homebrewDryRun = { "" }
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
        env.homebrewDryRun = { nil }
        #expect(MaintenanceChecks.check(task, env) == .skip("Could not ask Homebrew"))
        env.exists = { _ in false }
        #expect(MaintenanceChecks.check(task, env) == .skip("Not available on this Mac"))
    }

    @Test func cleansUpOnlyTheFormulaeWithOldVersionsAndSaysWhatWasFreed() throws {
        let temp = try TempDir()
        let glib = try temp.write("Cellar/glib/2.88.3/lib/libglib.dylib", String(repeating: "x", count: 2_000_000))
        let pcre = try temp.write("Cellar/pcre2/10.48/lib/libpcre2.dylib", String(repeating: "x", count: 1_000_000))
        let kegs = [glib, pcre].map { $0.deletingLastPathComponent().deletingLastPathComponent().path }
        let listing = kegs.map { "Would remove: \($0) (1 files, 1MB)" }.joined(separator: "\n")
        let remaining = LockedArray<String>([listing])
        let asked = LockedArray<[String]>([[]])
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.homebrewDryRun = { remaining.values[0] }
        env.homebrewCleanup = { names in
            asked.set(0, names)
            for keg in kegs { try? FileManager.default.removeItem(atPath: keg) }
            remaining.set(0, "")
            return true
        }

        let result = HomebrewCleanup.remove(taskID: "remove-old-homebrew-versions", env)
        #expect(asked.values == [["glib", "pcre2"]], "only the formulae that have old versions, each once")
        #expect(result.succeeded)
        #expect(result.message?.hasPrefix("Freed ") == true)
    }

    @Test func failsWhenHomebrewLeavesAnOldVersion() throws {
        let temp = try TempDir()
        let keg = try temp.write("Cellar/glib/2.88.3/lib/libglib.dylib", "x").deletingLastPathComponent().deletingLastPathComponent()
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.homebrewDryRun = { "Would remove: \(keg.path) (1 files, 1KB)" }
        env.homebrewCleanup = { _ in true }
        let result = HomebrewCleanup.remove(taskID: "remove-old-homebrew-versions", env)
        #expect(!result.succeeded)
        #expect(result.message == "Homebrew left 1 old version")
        env.homebrewCleanup = { _ in false }
        #expect(HomebrewCleanup.remove(taskID: "remove-old-homebrew-versions", env).message == "Homebrew could not clean up")
    }
}
