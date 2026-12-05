import Testing

@testable import FolderNotes

@Suite struct FolderOwnersTests {
    private let apps = ["us.zoom.xos": "zoom.us", "com.microsoft.OneDrive-mac": "OneDrive", "com.tinyspeck.slackmacgap": "Slack"]
    private func owner(_ segment: String) -> FolderOwner? {
        FolderOwners.owner(of: segment, appName: { apps[$0] }, teams: ["UBF8T346G9": "OneDrive"])
    }

    @Test func aFolderNamedForAnAppBelongsToIt() {
        #expect(owner("us.zoom.xos") == .app("zoom.us"))
        #expect(owner("com.tinyspeck.slackmacgap.ShipIt") == .app("Slack"), "a helper of the app, by the longest id start")
        #expect(owner("group.com.microsoft.OneDrive-mac") == .app("OneDrive"))
        #expect(owner("UBF8T346G9.OneDriveSuite") == .app("OneDrive"), "by the developer team that signed an installed app")
        #expect(owner("com.example.Gone.savedState") == .notInstalled(nil))
    }

    @Test func onlyAppIdsCanBeLeftBehind() {
        #expect(owner("com.example.gone") == .notInstalled(nil))
        #expect(owner("com.apple.Safari") == nil, "macOS's own services have no app to look for")
        #expect(owner("Homebrew") == nil)
        #expect(owner("node-gyp") == nil)
        #expect(owner("ZZZZZZZZZZ.something") == nil, "a team that signed nothing installed says nothing")
        #expect(owner("group.is.workflow.shortcuts") == nil, "Shortcuts' older name")
        #expect(owner("group.developer.apple.wwdc") == nil)
        let inCaches = FolderOwners.owner(of: "org.swift.swiftpm", appName: { _ in nil }, teams: [:], onlyApps: false)
        #expect(inCaches == nil, "a tool's cache, where names are not only apps'")
        let helper = FolderOwners.owner(of: "com.utmapp.QEMUHelper", appName: { _ in nil }, teams: [:], makers: ["com.utmapp"])
        #expect(helper == nil, "a helper of an installed maker's app is not left behind")
    }
}
