import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

/// Keeps each command and answers as if it ran, without running anything.
private final class RecordingShell: AdminShell, @unchecked Sendable {
    private(set) var commands: [[String]] = []
    func run(_ commands: [[String]]) -> String? {
        self.commands += commands
        return "OK startup\n"
    }
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[String]] = []
    var all: [[String]] { lock.withLock { stored } }
    func add(_ call: [String]) { lock.withLock { stored.append(call) } }
}

@Suite struct StartupControlTests {
    private func agent(_ root: TempDir, _ folder: String, label: String) throws -> URL {
        let plist: [String: Any] = ["Label": label, "ProgramArguments": ["/bin/sh"]]
        try FileManager.default.createDirectory(at: root.path(folder), withIntermediateDirectories: true)
        let url = root.path("\(folder)/\(label).plist")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
        return url
    }

    private func items(_ root: TempDir, calls: Calls, disabled: String = "") -> StartupItems {
        StartupItems(
            home: root.path("home"), trash: .folder(root.path("Trash")),
            systemFolders: [root.path("Library/LaunchAgents"), root.path("Library/LaunchDaemons")],
            launchctl: { arguments in
                calls.add(arguments)
                switch arguments.first {
                case "list": return "PID\tStatus\tLabel\n-\t78\tcom.example.agent\n412\t0\tcom.example.daemon\n"
                case "print-disabled":
                    return "\tdisabled services = {\n\t\t\"com.example.agent\" => \(disabled.isEmpty ? "enabled" : disabled)\n\t}\n"
                default: return ""
                }
            },
            backgroundItems: { BackgroundItems(loginItems: [], developerByPlist: [:]) })
    }

    @Test func itemsSayWhetherTheyAreTurnedOffAndHowTheyLastStopped() throws {
        let root = try TempDir()
        _ = try agent(root, "home/Library/LaunchAgents", label: "com.example.agent")
        let calls = Calls()
        let listed = items(root, calls: calls, disabled: "disabled").list()
        let item = try #require(listed.first)
        #expect(item.isDisabled)
        #expect(item.lastExitStatus == 78)
        #expect(!item.isRunning)
    }

    @Test func turningYourAgentOffStopsItAndKeepsItOffUntilTurnedOn() throws {
        let root = try TempDir()
        let plist = try agent(root, "home/Library/LaunchAgents", label: "com.example.agent")
        let calls = Calls()
        let startup = items(root, calls: calls)
        let item = try #require(startup.list().first)

        try startup.setEnabled(item, false, shell: RecordingShell())
        let uid = getuid()
        #expect(calls.all.suffix(2) == [["disable", "gui/\(uid)/com.example.agent"], ["bootout", "gui/\(uid)", plist.path]])
        try startup.setEnabled(item, true, shell: RecordingShell())
        #expect(calls.all.suffix(2) == [["enable", "gui/\(uid)/com.example.agent"], ["bootstrap", "gui/\(uid)", plist.path]])
        #expect(FileManager.default.fileExists(atPath: plist.path), "the file stays")
    }

    @Test func aServiceForEveryoneIsTurnedOffWithOnePassword() throws {
        let root = try TempDir()
        _ = try agent(root, "Library/LaunchDaemons", label: "com.example.daemon")
        let calls = Calls()
        let startup = items(root, calls: calls)
        let item = try #require(startup.list().first { $0.label == "com.example.daemon" })
        let shell = HelperShell(root: root.url, home: root.path("home"))

        try startup.setEnabled(item, false, shell: shell)

        #expect(shell.commands == [["startup", "disable", "com.example.daemon", item.plist.standardizedFileURL.path]])
        #expect(!calls.all.contains { $0.first == "disable" }, "never without the password")
    }

    @Test func macOSItemsAndOddLabelsAreRefused() throws {
        let root = try TempDir()
        _ = try agent(root, "home/Library/LaunchAgents", label: "com.apple.something")
        _ = try agent(root, "Library/LaunchDaemons", label: "com.example.bad'label")
        let calls = Calls()
        let startup = items(root, calls: calls)
        let listed = startup.list()
        for item in listed {
            #expect(throws: StartupRemovalError.self) { try startup.setEnabled(item, false, shell: RecordingShell()) }
        }
        #expect(!calls.all.contains { ["disable", "bootout"].contains($0.first) })
    }

    @Test func removingStartupItemsForEveryoneWaitsForNoOtherRemoval() throws {
        let root = try TempDir()
        try root.mkdir("Library/LaunchDaemons")
        try root.mkdir("home")
        let plist = root.path("Library/LaunchDaemons/com.adobe.updater.plist")
        try PropertyListSerialization.data(
            fromPropertyList: ["Label": "com.adobe.updater", "Program": "/usr/bin/true"] as [String: Any], format: .xml, options: 0
        ).write(to: plist)
        let lock = OperationLock(url: root.path("op.lock"))
        let startup = StartupItems(
            home: root.path("home"), trash: .folder(root.path("Trash")), lock: lock, systemFolders: [root.path("Library/LaunchDaemons")])
        let item = try #require(startup.list().first)
        let shell = HelperShell(root: root.url, home: root.path("home"))

        _ = lock.run("Clean") {
            #expect(throws: (any Error).self, "turned away while a clean runs") { try startup.removeForEveryone([item], shell: shell) }
        }

        #expect(shell.runs == 0, "no password prompt while a clean is running")
        #expect(FileManager.default.fileExists(atPath: plist.path))
    }
}
