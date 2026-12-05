import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskUsage

@Suite struct WholeDiskTests {
    @Test func topLevelShowsWhatAPersonCanActOn() throws {
        let volume = try TempDir()
        for folder in [
            "Applications", "Library", "System", "private", "opt/homebrew", "usr/local", "usr/bin", "Users/me", "Users/guest",
            "Users/Shared",
        ] {
            try volume.mkdir(folder)
        }
        let home = volume.path("Users/me")

        let entries = FolderSizes.wholeDiskEntries(volume: volume.url, home: home)

        #expect(entries.map(\.name) == ["Users/me", "Applications", "Library", "opt/homebrew", "usr/local", "Users/guest", "Users/Shared"])
        #expect(!entries.map(\.name).contains("System") && !entries.map(\.name).contains("private"))
    }
}

@Suite struct ProtectedFolderTests {
    @Test func aFolderThatWillNotOpenEvenWithFullDiskAccessIsProtectedByMacOS() throws {
        let root = try TempDir()
        let closed = try root.mkdir("closed")
        try root.write("closed/secret.bin", String(repeating: "x", count: 10_000))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

        let withAccess = FolderSizes.item(closed, access: DiskAccess(home: root.url, fullDiskAccess: true))
        #expect(withAccess.protectedByMacOS)
        #expect(withAccess.bytes == 0)
        let readable = FolderSizes.item(try root.mkdir("open"), access: DiskAccess(home: root.url, fullDiskAccess: true))
        #expect(!readable.protectedByMacOS)
    }
}
