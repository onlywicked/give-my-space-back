import Foundation
import TestSupport
import Testing

@testable import CleanEngine

/// A configuration made for a home keeps every file it reads or writes inside that home, so the CLI can work in any
/// home it is given.
@Suite struct EngineConfigHomeTests {
    @Test func everyFileOfAHomesConfigurationIsInsideIt() throws {
        let home = try TempDir()
        let config = EngineConfig.standard(home: home.url)
        for url in [config.settingsURL, config.cacheURL, config.protectedURL, try #require(config.custom)] + config.projectRoots {
            #expect(url.path.hasPrefix(home.url.path + "/"), "\(url.path)")
        }
        #expect(config.home == home.url)
    }
}
