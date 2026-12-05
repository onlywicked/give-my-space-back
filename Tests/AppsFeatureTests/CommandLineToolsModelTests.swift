import AppInventory
import Foundation
import Platform
import TestSupport
import Testing

@testable import AppsFeature

@MainActor @Suite struct CommandLineToolsModelTests {
    @Test func toolsAnotherToolNeedsCannotBeTickedAndRefusalsAreReported() async throws {
        let home = try TempDir()
        let info = """
            {"formulae": [
              {"name": "ffmpeg", "full_name": "ffmpeg", "desc": "Video", "installed": [{"version": "7.1", "installed_on_request": true,
                "runtime_dependencies": [{"full_name": "x265"}]}]},
              {"name": "x265", "full_name": "x265", "desc": "Encoder", "installed": [{"version": "4.0", "installed_on_request": true,
                "runtime_dependencies": []}]}
            ]}
            """
        let cellar = home.path("Cellar").path
        let source = CommandLineTools(
            home: home.url, lock: OperationLock(url: home.path("op.lock")), locate: { $0 == "brew" ? "/b/brew" : nil },
            run: { command in
                if command.contains("info") { return (0, info) }
                if command.contains("--cellar") { return (0, cellar) }
                if command.contains("services") { return (0, "[]") }
                return (0, "")
            })
        let model = CommandLineToolsModel(source: source)

        await model.load()
        let x265 = try #require(model.tools.first { $0.name == "x265" })
        model.toggle(x265)

        #expect(model.tools.count == 2)
        #expect(model.selected.isEmpty, "ffmpeg needs x265")
        #expect(x265.line == "Needed by ffmpeg")
        model.search = "ff"
        #expect(model.visible.map(\.name) == ["ffmpeg"])
    }
}
