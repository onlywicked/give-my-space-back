import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct AdvisoriesTests {
    private func app(_ relative: String, id: String, in root: TempDir) throws {
        try root.mkdir("\(relative)/Contents/MacOS")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleName": "x"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.path("\(relative)/Contents/Info.plist"))
        try root.write("\(relative)/Contents/MacOS/bin")
    }

    private func inventory(_ root: TempDir) -> AppInventory {
        AppInventory(
            applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
            trash: .folder(root.path("Trash")), lock: OperationLock(url: root.path("op.lock")))
    }

    @Test func aBrowsersProfilesAreOfferedToCheckAndAWalletIsCalledOut() throws {
        let root = try TempDir()
        try app("Applications/Brave Browser.app", id: "com.brave.Browser", in: root)
        let profiles = "home/Library/Application Support/BraveSoftware/Brave-Browser"
        try root.write("\(profiles)/Default/Bookmarks")
        try root.write("\(profiles)/Profile 1/Extensions/nkbihfbeogaeaoehlefnkodbefgpgknn/12.0_0/manifest.json")
        try root.write("\(profiles)/Profile 1/Extensions/aaaabbbbccccddddeeeeffffgggghhhh/1.0_0/manifest.json")

        let brave = try #require(inventory(root).scan(state: FixedSystemState()).first)
        let profile = try #require(brave.leftovers.first { $0.match == .browserProfile })
        #expect(profile.url.lastPathComponent == "Brave-Browser")
        #expect(profile.checkFirst, "bookmarks and passwords are never removed without a look")
        #expect(
            brave.advisories == ["A crypto wallet, MetaMask, is in this browser. Keep its recovery phrase before you remove the profiles."])
    }

    @Test func aFirefoxWalletIsFoundToo() throws {
        let root = try TempDir()
        try app("Applications/Firefox.app", id: "org.mozilla.firefox", in: root)
        try root.write("home/Library/Application Support/Firefox/Profiles/ab12.default-release/extensions/webextension@metamask.io.xpi")
        let firefox = try #require(inventory(root).scan(state: FixedSystemState()).first)
        #expect(firefox.leftovers.contains { $0.match == .browserProfile && $0.url.lastPathComponent == "Firefox" })
        #expect(firefox.advisories.first?.contains("MetaMask") == true)
    }

    @Test func aSystemExtensionAndAnInputSourceInUseAreCalledOut() throws {
        let root = try TempDir()
        try app("Applications/Typer.app", id: "com.example.typer", in: root)
        try root.mkdir("Applications/Typer.app/Contents/Library/SystemExtensions/com.example.typer.filter.systemextension")
        let toolbox: [String: Any] = [
            "AppleEnabledInputSources": [
                ["InputSourceKind": "Keyboard Layout", "KeyboardLayout Name": "U.S."],
                ["InputSourceKind": "Input Mode", "Bundle ID": "com.example.typer.inputmethod"],
            ]
        ]
        try root.mkdir("home/Library/Preferences")
        try PropertyListSerialization.data(fromPropertyList: toolbox, format: .xml, options: 0)
            .write(to: root.path("home/Library/Preferences/com.apple.HIToolbox.plist"))

        let typer = try #require(inventory(root).scan(state: FixedSystemState()).first)
        #expect(
            typer.advisories == [
                "It has a system extension, which can stay on after the app is gone. Check Login Items and Extensions in System Settings.",
                "It is one of your keyboard input sources. Switch to another one before you uninstall it.",
            ])
    }

    @Test func anOrdinaryAppHasNoAdvisories() throws {
        let root = try TempDir()
        try app("Applications/Plain.app", id: "com.example.plain", in: root)
        let plain = try #require(inventory(root).scan(state: FixedSystemState()).first)
        #expect(plain.advisories.isEmpty)
        #expect(!plain.leftovers.contains { $0.match == .browserProfile })
    }
}

@Suite struct SharedCopyTests {
    @Test func aSharedCopyKeepsEverythingElseItKnew() {
        let app = InstalledApp(
            url: URL(fileURLWithPath: "/Applications/A.app"), name: "A", bundleID: "com.example.a", version: "1", appBytes: 1,
            lastUsed: nil,
            leftovers: [], isRunning: false, needsDiskAccess: true, lockedPlaces: 2, installed: Date(timeIntervalSince1970: 5),
            advisories: ["x"])
        let shared = app.sharingBundleID()
        #expect(shared.sharesBundleID)
        #expect(shared.lockedPlaces == 2)
        #expect(shared.installed == Date(timeIntervalSince1970: 5))
        #expect(shared.advisories == ["x"])
    }
}
