import Testing

@testable import Platform

@Suite struct InstalledAppsTests {
    @Test func onlyRegisteredAppsWhosePathStillExistsCount() {
        let dump = """
            --------------------------------------------------------------------------------
            bundle id:                  1234
            path:                       /Applications/Claude.app (0x1)
            identifier:                 com.anthropic.claudefordesktop
            --------------------------------------------------------------------------------
            path:                       /Applications/Gone.app (0x2)
            identifier:                 com.example.Gone
            --------------------------------------------------------------------------------
            path:                       /Applications/My App (Beta).app (0x3)
            identifier:                 com.example.MyApp
            """
        let present: Set = ["/Applications/Claude.app", "/Applications/My App (Beta).app"]

        let ids = InstalledApps.bundleIDs(inDump: dump, exists: { present.contains($0) })

        #expect(ids == ["com.anthropic.claudefordesktop", "com.example.myapp"])
    }

    @Test func aLeftoverIsAnAppDataNameNoInstalledAppOwns() {
        let installed: Set = ["com.anthropic.claudefordesktop", "com.google.chrome"]
        #expect(InstalledApps.isLeftover(name: "com.example.Gone", installed: installed))
        #expect(InstalledApps.isLeftover(name: "com.example.Gone.plist", installed: installed))
        #expect(InstalledApps.isLeftover(name: "com.example.Gone.savedState", installed: installed))
        #expect(!InstalledApps.isLeftover(name: "com.anthropic.claudefordesktop", installed: installed))
        #expect(
            !InstalledApps.isLeftover(name: "com.anthropic.claudefordesktop.ShipIt", installed: installed), "a helper of an installed app")
        #expect(!InstalledApps.isLeftover(name: "com.Google.Chrome.plist", installed: installed), "case does not matter")
        #expect(!InstalledApps.isLeftover(name: "Q6L2SF6YDW.com.anthropic.claudefordesktop", installed: installed), "team-prefixed group")
        #expect(!InstalledApps.isLeftover(name: "com.apple.Safari", installed: installed), "macOS's own")
        #expect(!InstalledApps.isLeftover(name: "Google", installed: installed), "not an app id")
        #expect(!InstalledApps.isLeftover(name: "v1.2.3", installed: installed), "only looks like one")
        #expect(!InstalledApps.isLeftover(name: "com.google", installed: installed), "a vendor, not an app")
    }

    @Test func filesOfAVendorWithAnInstalledAppAreOwned() {
        let installed: Set = ["com.adobe.acrobat.dc", "com.google.android.studio", "com.anthropic.claudefordesktop"]
        #expect(!InstalledApps.isLeftover(name: "com.adobe.dunamis", installed: installed), "Acrobat's helper data")
        #expect(!InstalledApps.isLeftover(name: "com.android.Emulator.plist", installed: installed), "Android Studio's emulator")
        #expect(!InstalledApps.isLeftover(name: "group.com.apple.mail.plist", installed: installed), "Mail's group settings")
        #expect(!InstalledApps.isLeftover(name: "org.cups.PrintingPrefs.plist", installed: installed), "macOS printing")
        #expect(InstalledApps.isLeftover(name: "com.microsoft.VSCode.plist", installed: installed), "no Microsoft app is installed")
        #expect(InstalledApps.isLeftover(name: "group.com.example.gone.plist", installed: installed))
    }
}
