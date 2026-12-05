import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

@Suite struct CommandLineToolsTests {
    static let brewInfo = """
        {"formulae": [
          {"name": "ffmpeg", "full_name": "ffmpeg", "desc": "Play, record, convert and stream audio and video",
           "installed": [{"version": "7.1", "installed_on_request": true,
             "runtime_dependencies": [{"full_name": "x265", "version": "4.0"}]}]},
          {"name": "x265", "full_name": "x265", "desc": "H.265 encoder",
           "installed": [{"version": "4.0", "installed_on_request": true, "runtime_dependencies": []}]},
          {"name": "libvpx", "full_name": "libvpx", "desc": "VP8/VP9 codec",
           "installed": [{"version": "1.14", "installed_on_request": false, "runtime_dependencies": []}]},
          {"name": "postgresql@16", "full_name": "postgresql@16", "desc": "Object-relational database system",
           "installed": [{"version": "16.4", "installed_on_request": true, "runtime_dependencies": []}]}
        ], "casks": []}
        """
    static let services = """
        [{"name": "postgresql@16", "status": "started", "user": "me"}, {"name": "ffmpeg", "status": "none", "user": null}]
        """

    @Test func homebrewListsWhatYouInstalledWithWhatNeedsIt() throws {
        let cellar = try TempDir()
        try cellar.write("ffmpeg/7.1/bin/ffmpeg", String(repeating: "x", count: 8192))
        let tools = CommandLineTools.homebrew(info: Self.brewInfo, services: Self.services, cellar: cellar.url)

        #expect(tools.map(\.name).sorted() == ["ffmpeg", "postgresql@16", "x265"], "dependencies you did not ask for are not listed")
        #expect(tools.first { $0.name == "x265" }?.neededBy == ["ffmpeg"])
        #expect(tools.first { $0.name == "postgresql@16" }?.runsInBackground == true)
        #expect(tools.first { $0.name == "ffmpeg" }?.bytes ?? 0 > 0)
        #expect(tools.first { $0.name == "ffmpeg" }?.summary == "Play, record, convert and stream audio and video")
    }

    @Test func pipxAndUvToolsAreRead() {
        let pipx = CommandLineTools.pipx(
            list: #"{"venvs": {"poetry": {"metadata": {"main_package": {"package_version": "1.8.4"}}}}}"#,
            venvs: URL(fileURLWithPath: "/nowhere"))
        let uv = CommandLineTools.uv(
            list: "ruff v0.8.1\n- ruff\nblack v24.10.0\n- black\n- blackd\n", tools: URL(fileURLWithPath: "/nowhere"))

        #expect(pipx.map(\.name) == ["poetry"] && pipx.first?.version == "1.8.4" && pipx.first?.manager == .pipx)
        #expect(uv.map(\.name) == ["ruff", "black"] && uv.last?.version == "24.10.0" && uv.first?.manager == .uv)
    }

    @Test func theCaskThatInstalledAnAppIsFoundByTheAppsName() {
        let info = """
            {"formulae": [], "casks": [
              {"token": "visual-studio-code", "artifacts": [{"app": ["Visual Studio Code.app"]}, {"binary": ["code"]}]},
              {"token": "orbstack", "artifacts": [{"uninstall": [{"quit": "dev.orbstack.OrbStack"}]}, {"app": ["OrbStack.app"]}]}
            ]}
            """
        #expect(CommandLineTools.cask(owning: "OrbStack.app", info: info) == "orbstack")
        #expect(CommandLineTools.cask(owning: "Safari.app", info: info) == nil)
    }

    @Test func homebrewIsNeverAskedAboutAnAppOutsideTheApplicationsFolders() throws {
        let home = try TempDir()
        let calls = Calls()
        let tools = CommandLineTools(
            home: home.url, lock: OperationLock(url: home.path("op.lock")), locate: { _ in "/b/brew" },
            run: { command in
                calls.append(command)
                return (0, #"{"casks": [{"token": "postman", "artifacts": [{"app": ["Postman.app"]}]}]}"#)
            })

        tools.forgetCask(ofApp: home.path("Elsewhere/Postman.app"))
        #expect(calls.all.isEmpty, "a test's fake app is never a real cask")

        tools.forgetCask(ofApp: URL(fileURLWithPath: "/Applications/gmsb-gone-\(UUID().uuidString).app"))
        #expect(calls.all.count == 1, "looked up, but no cask owns it, so nothing is uninstalled")
    }

    @Test func npmGlobalPackagesAreReadWithoutNpmItself() throws {
        let root = try TempDir()
        try root.write("@anthropic-ai/claude-code/cli.js", String(repeating: "x", count: 8192))
        let list = """
            {"dependencies": {"@anthropic-ai/claude-code": {"version": "2.1.3"}, "npm": {"version": "11.0.0"},
             "corepack": {"version": "0.30.0"}, "@openai/codex": {"version": "0.50.0"}}}
            """
        let tools = CommandLineTools.npm(list: list, root: root.url)

        #expect(tools.map(\.name) == ["@anthropic-ai/claude-code", "@openai/codex"])
        #expect(tools.first?.manager == .npm && tools.first?.version == "2.1.3" && (tools.first?.bytes ?? 0) > 0)
    }

    @Test func uninstallStopsServicesUsesEachToolsOwnCommandAndRefusesWhatIsNeeded() throws {
        let home = try TempDir()
        let calls = Calls()
        let tools = CommandLineTools(
            home: home.url, lock: OperationLock(url: home.path("op.lock")),
            locate: { $0 == "brew" ? "/opt/homebrew/bin/brew" : $0 == "pipx" ? "/x/pipx" : nil },
            run: { command in
                calls.append(command)
                if command.contains("info") { return (0, Self.brewInfo) }
                if command.contains("services") && command.contains("list") { return (0, Self.services) }
                return (0, "")
            })
        let listed = CommandLineTools.homebrew(info: Self.brewInfo, services: Self.services, cellar: home.url)
        let postgres = try #require(listed.first { $0.name == "postgresql@16" })
        let x265 = try #require(listed.first { $0.name == "x265" })
        let poetry = CommandLineTool(name: "poetry", manager: .pipx, version: "1.8.4", summary: nil, bytes: 1, folder: nil)

        let failures = tools.uninstall([postgres, x265, poetry])

        #expect(failures.map(\.name) == ["x265"], "ffmpeg still needs x265")
        // Reads (info, --cellar, services list) aside, these are the changes, in order.
        let ran = calls.all.filter { !$0.contains("info") && !$0.contains("--cellar") && !($0.contains("services") && $0.contains("list")) }
        #expect(
            ran == [
                ["/opt/homebrew/bin/brew", "services", "stop", "postgresql@16"],
                ["/opt/homebrew/bin/brew", "uninstall", "postgresql@16"],
                ["/opt/homebrew/bin/brew", "autoremove"],
                ["/x/pipx", "uninstall", "poetry"],
            ])
    }
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [[String]] = []
    func append(_ command: [String]) { lock.withLock { commands.append(command) } }
    var all: [[String]] { lock.withLock { commands } }
}
