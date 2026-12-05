import Foundation
import Testing

@testable import Maintenance

@Suite struct LaunchServicesPruneTests {
    @Test func onlyAppsWhosePathIsGoneAreListed() {
        let dump = """
            path:                       /Applications/Gone.app (0x1a2b)
            path:                       /Applications/Present.app (0x1a2c)
            path:                       /System/Library/CoreServices/Finder.app (0x1a2d)
            path:                       /Volumes/External/Tool.app (0x1a2e)
            path:                       /Applications/Gone.app (0x1a2f)
            path:                       /Applications/Gone.app/Contents/Frameworks/Helper.framework (0x1a30)
            name:                       Gone
            """
        let present: Set = ["/Applications/Present.app", "/System/Library/CoreServices/Finder.app"]

        let missing = LaunchServicesPrune.missingApps(inDump: dump, exists: { present.contains($0) })

        #expect(missing == ["/Applications/Gone.app"])
    }

    @Test func pathsWithSpacesAndParenthesesParse() {
        let dump = "path:                       /Applications/My App (Beta).app (0x99)"
        #expect(LaunchServicesPrune.missingApps(inDump: dump, exists: { _ in false }) == ["/Applications/My App (Beta).app"])
    }

    @Test func noTaskResetsTheWholeDatabase() {
        let all = MaintenanceTask.all
        #expect(!all.contains { task in task.commands.contains { $0.contains("-kill") } })
        let prune = all.first { $0.id == "prune-deleted-apps" }
        #expect(prune?.title == "Remove deleted apps from Open With")
        #expect(prune?.needsAdmin == false)
        #expect(prune?.job == .pruneDeletedApps)
    }
}

@Suite struct LaunchServicesPruneRunTests {
    @Test func eachAppIsCheckedAgainRightBeforeItIsUnregistered() {
        let dump = """
            path:                       /Applications/Gone.app (0x1)
            path:                       /Applications/Back.app (0x2)
            """
        var present: Set<String> = []
        var unregistered: [String] = []
        let result = LaunchServicesPrune.prune(
            dump: dump, taskID: "t",
            absent: { path in
                let gone = !present.contains(path)
                // Back.app is restored while Gone.app is being unregistered.
                if path == "/Applications/Gone.app" && !unregistered.isEmpty { present.insert("/Applications/Back.app") }
                return gone
            },
            unregister: { path in
                unregistered.append(path)
                present.insert("/Applications/Back.app")
                return true
            })

        #expect(unregistered == ["/Applications/Gone.app"])
        #expect(result.succeeded)
    }

    @Test func onlyATrulyMissingPathCountsAsAbsent() throws {
        #expect(LaunchServicesPrune.isAbsent("/no/such/place.app"))
        #expect(!LaunchServicesPrune.isAbsent("/System/Library/CoreServices/Finder.app"))
    }
}

@Suite struct UnavailableSimulatorsTaskTests {
    @Test func removesUnavailableSimulatorsWithXcodesOwnTool() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "delete-unavailable-simulators" })
        #expect(task.job == .removeUnavailableSimulators)
        #expect(task.needsAdmin == false)
        #expect(task.requires == "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl")
    }

    @Test func countsEveryUnavailableDeviceAcrossRuntimes() {
        let json = Data(
            #"{"devices":{"iOS-17-0":[{"name":"iPhone 15"},{"name":"iPad"}],"iOS-18-0":[],"watchOS-10":[{"name":"Watch"}]}}"#.utf8)
        #expect(Simulators.count(inList: json) == 3)
        #expect(Simulators.count(inList: Data("not json".utf8)) == nil)
    }
}

@Suite struct RestoredTasksTests {
    @Test func everyTaskThatWasOfferedBeforeIsStillOffered() {
        let ids = Set(MaintenanceTask.all.map(\.id))
        for id in ["restart-dock-finder", "clear-font-caches", "flush-dns", "rebuild-spotlight", "delete-unavailable-simulators"] {
            #expect(ids.contains(id), "\(id)")
        }
    }
}
