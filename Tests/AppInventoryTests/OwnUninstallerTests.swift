import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct OwnUninstallerTests {
    private func app(_ relative: String, id: String, in root: TempDir) throws {
        try root.mkdir("\(relative)/Contents/MacOS")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": "x"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("\(relative)/Contents/Info.plist"))
        try root.write("\(relative)/Contents/MacOS/bin")
    }

    private func scan(_ root: TempDir) -> [InstalledApp] {
        AppInventory(applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true)
            .scan(state: FixedSystemState())
    }

    @Test func anUninstallerInsideTheAppIsFound() throws {
        let root = try TempDir()
        try app("Applications/zoom.us.app", id: "us.zoom.xos", in: root)
        try app("Applications/zoom.us.app/Contents/Frameworks/ZoomUninstaller.app", id: "us.zoom.uninstaller", in: root)
        let zoom = try #require(scan(root).first)
        #expect(zoom.ownUninstaller?.lastPathComponent == "ZoomUninstaller.app")
    }

    @Test func anUninstallerBesideTheAppIsFoundByItsName() throws {
        let root = try TempDir()
        try app("Applications/Sentinel.app", id: "com.example.sentinel", in: root)
        try app("Applications/Uninstall Sentinel.app", id: "com.example.sentinel.uninstaller", in: root)
        try app("Applications/Uninstall Other.app", id: "com.example.other.uninstaller", in: root)
        let sentinel = try #require(scan(root).first { $0.bundleID == "com.example.sentinel" })
        #expect(sentinel.ownUninstaller?.lastPathComponent == "Uninstall Sentinel.app")
        let other = try #require(scan(root).first { $0.bundleID == "com.example.other.uninstaller" })
        #expect(other.ownUninstaller == nil, "an uninstaller is not its own uninstaller")
    }

    @Test func mostAppsHaveNone() throws {
        let root = try TempDir()
        try app("Applications/Plain.app", id: "com.example.plain", in: root)
        #expect(try #require(scan(root).first).ownUninstaller == nil)
    }
}
