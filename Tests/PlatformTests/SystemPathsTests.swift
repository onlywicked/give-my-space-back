import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct SystemPathsTests {
    @Test func onlyTheAllowedSystemPlacesPass() throws {
        let root = try TempDir()
        let safety = PathSafety(home: root.path("Users/me"), systemRoot: root.url)
        try root.write("private/var/log/system.log.0.gz")
        try root.write("Library/Caches/a.cache")
        try root.write("Applications/Install macOS Tahoe.app/Contents/Info.plist")
        try root.write("Applications/Safari.app/Contents/Info.plist")
        try root.write("System/Library/x")

        #expect(safety.checkSystem(root.path("private/var/log/system.log.0.gz")) == .ok)
        #expect(safety.checkSystem(root.path("Library/Caches/a.cache")) == .ok)
        #expect(safety.checkSystem(root.path("Applications/Install macOS Tahoe.app")) == .ok)
        #expect(safety.checkSystem(root.path("Applications/Safari.app")) != .ok)
        #expect(safety.checkSystem(root.path("System/Library/x")) != .ok)
        #expect(safety.checkSystem(root.path("private/var/log")) != .ok, "never an allowed folder itself")
        #expect(safety.checkSystem(root.path("private/var/log/../../../System/Library/x")) != .ok)
    }

    @Test func placesShownForSizeAreReadableButNeverRemovable() throws {
        let root = try TempDir()
        let safety = PathSafety(home: root.path("Users/me"), systemRoot: root.url)
        let inbox = try root.mkdir("Library/Developer/CoreSimulator/Images/Inbox")
        #expect(safety.checkSizeOnly(inbox) == .ok)
        #expect(safety.checkSystem(inbox) != .ok)
        #expect(safety.checkSizeOnly(root.path("Library/Developer/CoreSimulator/Images")) != .ok)
        #expect(SystemPaths.allowsSizeOnly(pattern: "/Library/Developer/CoreSimulator/Images/Inbox"))
        #expect(!SystemPaths.allowsSizeOnly(pattern: "/Library/Developer/CoreSimulator/Images/Inbox/../../Devices"))
    }

    @Test func aSymlinkInsideAnAllowedPlaceIsRefused() throws {
        let root = try TempDir()
        let safety = PathSafety(home: root.path("Users/me"), systemRoot: root.url)
        try root.write("System/Library/precious")
        try FileManager.default.createDirectory(at: root.path("Library/Caches"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.path("Library/Caches/link"), withDestinationURL: root.path("System/Library"))

        #expect(safety.checkSystem(root.path("Library/Caches/link")) != .ok)
        #expect(safety.checkSystem(root.path("Library/Caches/link/precious")) != .ok)
    }

    @Test func patternsAreCheckedBeforeAnythingIsRead() {
        #expect(SystemPaths.allows(pattern: "/private/var/log/*.gz"))
        #expect(SystemPaths.allows(pattern: "/Library/Caches/*.cache"))
        #expect(SystemPaths.allows(pattern: "/Applications/Install macOS *.app"))
        #expect(!SystemPaths.allows(pattern: "/Applications/*.app"))
        #expect(!SystemPaths.allows(pattern: "/private/var/*"))
        #expect(!SystemPaths.allows(pattern: "/Library/Caches"))
        #expect(!SystemPaths.allows(pattern: "/Library/Caches/../../System"))
    }

    @Test func theSoundLibraryIsAllowedOnlyAsItsThreeWholeFolders() {
        #expect(SystemPaths.allows(pattern: "/Library/Application Support/GarageBand"))
        #expect(SystemPaths.allows(pattern: "/Library/Application Support/Logic"))
        #expect(SystemPaths.allows(pattern: "/Library/Audio/Apple Loops"))
        #expect(!SystemPaths.allows(pattern: "/Library/Application Support/Other"))
        #expect(!SystemPaths.allows(pattern: "/Library/Application Support/*"))
        #expect(!SystemPaths.allows(pattern: "/Library/Audio/Plug-Ins"))
    }

    @Test func realPrivateVarPathsPassOnTheRealDisk() throws {
        let safety = PathSafety(home: try TempDir().url)
        let log = try #require(
            try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/private/var/log"), includingPropertiesForKeys: nil).first
        )
        #expect(safety.checkSystem(log) == .ok, "\(log.path) is spelled /private/var, which standardizing turns into /var")
    }
}
