import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct DiskAccessTests {
    @Test func protectedPlacesNeedAccessAndOthersDoNot() throws {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let access = DiskAccess(home: home, fullDiskAccess: false)

        for path in [
            "Library/Containers/com.microsoft.OneDrive-mac", "Library/Group Containers/UBF8T346G9.OneDriveSuite",
            "Library/CloudStorage/OneDrive-Personal", "Library/Mobile Documents", "Library/Mail", "Library/Messages",
            "Library/Safari", "Documents/report.pdf", "Desktop", "Downloads/x.zip", "Pictures/Photos Library.photoslibrary",
        ] {
            #expect(access.needsPermission(home.appendingPathComponent(path)), "\(path)")
        }
        for path in ["Library/Caches/com.example", "code/app/node_modules", ".bun/install/cache", "Library/Application Support/Claude"] {
            #expect(!access.needsPermission(home.appendingPathComponent(path)), "\(path)")
        }
    }

    @Test func everyPhotoLibraryNeedsAccess() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let access = DiskAccess(home: home, fullDiskAccess: false)

        // Opening any of these asks for the Photo Library, wherever the library is and whatever it is called.
        for path in [
            "Library/Photos/Libraries/Syndication.photoslibrary/database",
            "Library/Photos/Libraries/Application/com.apple.GenerativePlayground/0.photoslibrary",
            "Pictures/Trip 2024.photoslibrary", "code/old/Archive.photoslibrary/originals",
        ] {
            #expect(access.needsPermission(home.appendingPathComponent(path)), "\(path)")
        }
        #expect(!access.needsPermission(home.appendingPathComponent("Pictures/screenshot.png")))
        #expect(!access.needsPermission(home.appendingPathComponent("code/photoslibrary-viewer")))
    }

    @Test func fullDiskAccessOpensEverythingButCloudFiles() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let access = DiskAccess(home: home, fullDiskAccess: true)

        #expect(!access.needsPermission(home.appendingPathComponent("Library/Containers/com.microsoft.OneDrive-mac")))
        #expect(!access.needsPermission(home.appendingPathComponent("Documents")))
        #expect(access.isCloudStorage(home.appendingPathComponent("Library/CloudStorage/OneDrive-Personal/file")))
        #expect(access.isCloudStorage(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")))
    }

    @Test func iCloudDrivesTrashIsReadOnlyWithFullDiskAccess() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let trashItem = home.appendingPathComponent("Library/Mobile Documents/.Trash/Old.pages")
        let withAccess = DiskAccess(home: home, fullDiskAccess: true)
        let without = DiskAccess(home: home, fullDiskAccess: false)

        #expect(!withAccess.needsPermission(trashItem))
        #expect(without.needsPermission(trashItem))
        #expect(withAccess.needsPermission(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/a.pages")))
        #expect(withAccess.needsPermission(home.appendingPathComponent("Library/Mobile Documents")), "never listed")
        #expect(withAccess.leadsToReadableTrash(home.appendingPathComponent("Library/Mobile Documents")))
        #expect(!without.leadsToReadableTrash(home.appendingPathComponent("Library/Mobile Documents")))
        #expect(!withAccess.leadsToReadableTrash(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")))
    }

    @Test func sizerSkipsWhatItMayNotRead() throws {
        let home = try TempDir()
        try home.write("Library/Caches/a.bin", String(repeating: "a", count: 40_000))
        try home.write("Library/Containers/com.other/Data/b.bin", String(repeating: "b", count: 400_000))
        let access = DiskAccess(home: home.url, fullDiskAccess: false)

        let partial = Sizer.allocatedBytes(of: home.path("Library"), skipping: access)
        let everything = Sizer.allocatedBytes(of: home.path("Library"))

        #expect(partial < 100_000, "the container is not read")
        #expect(everything > 400_000)
    }

    @Test func theTrashIsGuarded() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(DiskAccess(home: home, fullDiskAccess: false).needsPermission(home.appendingPathComponent(".Trash/old.dmg")))
        #expect(!DiskAccess(home: home, fullDiskAccess: true).needsPermission(home.appendingPathComponent(".Trash")))
    }

    @Test func musicAndTVLibrariesNeedAccess() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let access = DiskAccess(home: home, fullDiskAccess: false)

        // Opening these asks for Apple Music and the media library.
        for path in [
            "Music/Music/Music Library.musiclibrary", "Music/iTunes/Old.musiclibrary/Library.musicdb", "Movies/TV/TV Library.tvlibrary",
        ] {
            #expect(access.needsPermission(home.appendingPathComponent(path)), "\(path)")
        }
        #expect(!access.needsPermission(home.appendingPathComponent("Music/Music/Media.localized")))
        let full = DiskAccess(home: home, fullDiskAccess: true)
        #expect(full.needsPermission(home.appendingPathComponent("Music/Music/Music Library.musiclibrary")), "even with Full Disk Access")
    }
}

@Suite struct ICloudDriveMeasureTests {
    @Test func iCloudDriveIsMeasuredWithFullDiskAccessButNeverListed() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let inside = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Work")
        let full = DiskAccess(home: home, fullDiskAccess: true)
        #expect(full.mayMeasure(inside))
        #expect(full.needsPermission(inside), "Disk Map still never opens it")
        #expect(!DiskAccess(home: home, fullDiskAccess: false).mayMeasure(inside))
        #expect(
            !full.mayMeasure(home.appendingPathComponent("Library/CloudStorage/OneDrive-Personal")), "other cloud drives are never read")
        #expect(full.mayMeasure(home.appendingPathComponent("Library/Caches")))
    }

    @Test func aFolderMacOSKeepsOnlyInTheCloudIsNeverOpened() {
        #expect(Sizer.isDataless(flags: UInt32(SF_DATALESS)))
        #expect(Sizer.isDataless(flags: UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)))
        #expect(!Sizer.isDataless(flags: UInt32(UF_HIDDEN)))
    }
}

@Suite struct DiskAccessStateTests {
    @Test func aFileThatOpensIsGrantedAndOneThatIsMissingIsUnknown() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(DiskAccess.probeState(path: file.path) == .granted)
        #expect(DiskAccess.probeState(path: "/gmsb-no-such-folder/TCC.db") == .unknown)
    }
}
