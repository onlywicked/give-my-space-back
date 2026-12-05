import Foundation
import TestSupport
import Testing

@testable import AppInventory

/// What other programs print and the feeds apps read, broken at random, never crash the parsers, and versions compare
/// the same way however they are written.
@Suite struct ParserFuzzTests {
    private let leftovers = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data/app-leftovers.yaml")

    @Test func brokenLeftoverPlacesAreRefusedWithoutCrashing() throws {
        let text = try String(contentsOf: leftovers, encoding: .utf8)
        var fuzz = Fuzz()
        for _ in 0..<max(30, Fuzz.rounds / 5) { _ = try? LeftoverLocations.decode(fuzz.mutate(text)) }
    }

    @Test func brokenFeedsAndConfigurationsNeverCrash() {
        let appcast = """
            <?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item><sparkle:shortVersionString>1.5.1</sparkle:shortVersionString><sparkle:version>151</sparkle:version></item>
            <item><sparkle:channel>beta</sparkle:channel><sparkle:shortVersionString>2.0</sparkle:shortVersionString></item>
            </channel></rss>
            """
        let config = """
            Checking configuration...<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
            <key>RegisteredApplications</key><dict><key>/Applications/Microsoft Teams.app</key><dict>
            <key>Application ID</key><string>TEAMS21</string></dict></dict></dict></plist>
            """
        let brew = """
            {"formulae": [{"name": "ffmpeg", "full_name": "ffmpeg", "desc": "Video", "installed": [{"version": "7.1",
              "installed_on_request": true, "runtime_dependencies": [{"full_name": "x265"}]}]}]}
            """
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds * 3 {
            _ = Appcast.newest(in: Data(fuzz.mutate(appcast).utf8), installed: fuzz.string(maxPieces: 3), build: fuzz.string(maxPieces: 2))
            _ = MicrosoftAutoUpdate.registered(inConfig: fuzz.bool() ? fuzz.mutate(config) : fuzz.string())
            _ = CommandLineTools.homebrew(info: fuzz.mutate(brew), services: fuzz.mutate("[]"), cellar: URL(fileURLWithPath: "/c"))
        }
    }

    @Test func versionsCompareConsistentlyHoweverTheyAreWritten() {
        var fuzz = Fuzz()
        for round in 0..<Fuzz.rounds * 10 {
            let a =
                fuzz.bool()
                ? "\(fuzz.int(0..<30)).\(fuzz.int(0..<30))" + (fuzz.bool() ? ".\(fuzz.int(0..<9))" : "") : fuzz.string(maxPieces: 4)
            let b = fuzz.bool() ? "\(fuzz.int(0..<30)).\(fuzz.int(0..<30))" : fuzz.string(maxPieces: 4)
            #expect(!AppVersion.isNewer(a, than: a), "round \(round): \(a) is not newer than itself")
            #expect(!(AppVersion.isNewer(a, than: b) && AppVersion.isNewer(b, than: a)), "round \(round): \(a) and \(b)")
        }
    }
}
