import Foundation
import TestSupport
import Testing

@testable import AppInventory

/// Writes a background items database the way macOS does: a keyed archive of `Storage` holding `ItemRecord`s per user.
@objc(GMSBFakeRecord) private final class FakeRecord: NSObject, NSCoding {
    let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) {
        for (key, value) in values {
            if let number = value as? Int { coder.encode(number, forKey: key) } else { coder.encode(value, forKey: key) }
        }
    }
}

@objc(GMSBFakeStorage) private final class FakeStorage: NSObject, NSCoding {
    let byUser: NSDictionary
    init(_ byUser: [String: [FakeRecord]]) { self.byUser = byUser as NSDictionary }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) { coder.encode(byUser, forKey: "itemsByUserIdentifier") }
}

@Suite struct BackgroundItemsTests {
    private func database(_ dir: TempDir) throws -> URL {
        let user = "F27E02D4-771D-411A-9F9A-09B8067D9A56"
        let records = [
            FakeRecord([
                "type": 4, "disposition": 11, "name": "1Password Launcher", "developerName": "AgileBits Inc.",
                "identifier": "4.com.1password.1password-launcher", "bundleIdentifier": "com.1password.1password-launcher",
            ]),
            FakeRecord(["type": 4, "disposition": 10, "name": "OneDrive Launcher", "identifier": "4.com.microsoft.OneDriveLauncher"]),
            FakeRecord([
                "type": 65544, "disposition": 9, "name": "GoogleUpdater", "developerName": "Google LLC",
                "identifier": "8.com.google.GoogleUpdater.wake",
                "url": NSURL(fileURLWithPath: "/Users/me/Library/LaunchAgents/com.google.GoogleUpdater.wake.plist"),
            ]),
            FakeRecord(["type": 2, "disposition": 10, "name": "Xcode", "identifier": "2.com.apple.dt.Xcode"]),
        ]
        let other = [FakeRecord(["type": 4, "disposition": 11, "name": "Someone Else", "identifier": "4.com.example.else"])]
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.setClassName("ItemRecord", for: FakeRecord.self)
        archiver.setClassName("Storage", for: FakeStorage.self)
        archiver.encode(FakeStorage([user: records, "FFFFEEEE-DDDD-CCCC-BBBB-AAAA00000000": other]), forKey: "store")
        archiver.encode(16, forKey: "version")
        archiver.finishEncoding()
        let file = dir.path("BackgroundItems-v16.btm")
        try FileManager.default.createDirectory(at: dir.url, withIntermediateDirectories: true)
        try archiver.encodedData.write(to: file)
        try Data("old".utf8).write(to: dir.path("BackgroundItems-v9.btm"))
        return file
    }

    @Test func loginItemsOfThisUserWithWhetherTheyAreOn() throws {
        let dir = try TempDir()
        _ = try database(dir)
        let file = try #require(BackgroundItems.latestFile(in: dir.url))
        #expect(file.lastPathComponent == "BackgroundItems-v16.btm", "the newest version, by number")

        let items = try #require(BackgroundItems.read(file, user: "F27E02D4-771D-411A-9F9A-09B8067D9A56"))
        #expect(items.loginItems.map(\.name) == ["1Password Launcher", "OneDrive Launcher"])
        #expect(items.loginItems.map(\.isOn) == [true, false])
        #expect(items.loginItems.first?.developer == "AgileBits Inc.")
        #expect(items.loginItems.first?.bundleID == "com.1password.1password-launcher")
        #expect(items.developerByPlist["/Users/me/Library/LaunchAgents/com.google.GoogleUpdater.wake.plist"] == "Google LLC")
        #expect(BackgroundItems.read(dir.path("BackgroundItems-v9.btm"), user: "x") == nil, "not an archive")
    }
}
