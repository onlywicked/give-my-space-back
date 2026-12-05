import Testing

@testable import CleanEngine

@Suite struct InstallerMatchTests {
    private let apps = ["Postman", "Google Chrome", "zoom.us", "Arc", "Visual Studio Code", "1Password"]

    @Test func namesTheInstalledAppAnInstallerIsFor() {
        #expect(InstallerMatch.app(forInstaller: "Postman-osx-12.27.5-arm64.dmg", apps: apps) == "Postman")
        #expect(InstallerMatch.app(forInstaller: "googlechrome.dmg", apps: apps) == "Google Chrome")
        #expect(InstallerMatch.app(forInstaller: "Google Chrome 131.dmg", apps: apps) == "Google Chrome")
        #expect(InstallerMatch.app(forInstaller: "ZoomUS.pkg", apps: apps) == "zoom.us")
        #expect(InstallerMatch.app(forInstaller: "1Password-latest.pkg", apps: apps) == "1Password")
    }

    @Test func aShortOrPartialNameIsNeverEnough() {
        #expect(InstallerMatch.app(forInstaller: "Archive Utility Setup.dmg", apps: apps) == nil, "Arc is too short to match inside a word")
        #expect(InstallerMatch.app(forInstaller: "Arc-1.2.dmg", apps: apps) == "Arc", "a short name still matches the whole first word")
        #expect(InstallerMatch.app(forInstaller: "Postmanly.dmg", apps: apps) == nil, "another word that starts the same")
        #expect(InstallerMatch.app(forInstaller: "VSCode-darwin.zip", apps: apps) == nil)
    }
}
