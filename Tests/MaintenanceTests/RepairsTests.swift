import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct DiskImagesTests {
    private let info = """
        {"images": [
          {"image-path": "/System/Library/AssetsV2/x/runtime.dmg", "system-entities": [{"mount-point": "/Library/Developer/CoreSimulator/Volumes/iOS_23F77"}]},
          {"image-path": "/Users/me/Downloads/Tool.dmg", "system-entities": [{"dev-entry": "/dev/disk9"}, {"mount-point": "/Volumes/Tool"}]},
          {"image-path": "/Users/me/Downloads/Search.dmg", "system-entities": [{"mount-point": "/Volumes/Search"}]}
        ]}
        """

    @Test func onlyImagesYouMountedCountAndOneInUseStays() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "eject-disk-images" })
        let ejected = LockedArray<String>([])
        var env = MaintenanceEnvironment.live
        env.diskImages = { self.info }
        env.ejectDiskImage = { mount in
            ejected.append(mount)
            return mount != "/Volumes/Search"
        }
        #expect(MaintenanceChecks.check(task, env) == .ready(note: "2 mounted"))
        let result = DiskImages.eject(taskID: task.id, env)
        #expect(ejected.values == ["/Volumes/Tool", "/Volumes/Search"], "never a simulator's image")
        #expect(result == MaintenanceResult(taskID: task.id, succeeded: true, message: "Ejected 1; 1 is in use"))
        env.diskImages = { #"{"images": []}"# }
        #expect(MaintenanceChecks.check(task, env) == .skip("None found"))
    }
}

@Suite struct BrokenCommandLinksTests {
    @Test func linksToNothingInYourCommandFoldersGoToTheTrash() throws {
        let home = try TempDir()
        let tool = try home.write(".local/share/tool/2.0/tool", "t")
        try FileManager.default.createDirectory(at: home.path(".local/bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.path(".local/bin/tool"), withDestinationURL: tool)
        try FileManager.default.createSymbolicLink(atPath: home.path(".local/bin/gone").path, withDestinationPath: "../share/gone/1.0/gone")
        try FileManager.default.createSymbolicLink(
            atPath: home.path(".local/bin/disk").path, withDestinationPath: "/Volumes/gmsb-no-such-disk/x")
        var env = MaintenanceEnvironment.live
        env.home = home.url
        env.trash = .folder(home.path("Trash"))

        #expect(BrokenCommandLinks.find(env).map(\.lastPathComponent) == ["gone"], "a link to a disk not plugged in stays")
        let result = BrokenCommandLinks.remove(taskID: "remove-broken-command-links", env)
        #expect(result.succeeded)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: home.path(".local/bin/gone").path)) == nil)
        #expect(FileManager.default.fileExists(atPath: home.path(".local/bin/tool").path))
    }
}

@Suite struct SharedFileListsTests {
    @Test func anUnreadableRecentItemsListIsCorruptLikeAPreferenceFile() throws {
        let home = try TempDir()
        let lists = "Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
        _ = try home.write("\(lists)/com.example.App.sfl4", "not a property list")
        let good = try PropertyListSerialization.data(fromPropertyList: ["items": []], format: .binary, options: 0)
        try FileManager.default.createDirectory(at: home.path(lists), withIntermediateDirectories: true)
        try good.write(to: home.path("\(lists)/com.example.Good.sfl4"))
        var env = MaintenanceEnvironment.live
        env.home = home.url
        #expect(CorruptPreferences.find(env).map(\.lastPathComponent) == ["com.example.App.sfl4"])
    }
}
