import Foundation
import Platform
import Testing

@testable import Maintenance

@Suite struct SimulatorRuntimesTests {
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private struct Fake {
        let id: String
        let platform: String
        let version: String
        let used: String?
        var deletable = true
    }

    private func list(_ runtimes: [Fake]) -> String {
        let entries = runtimes.map { runtime in
            let used = runtime.used.map { "\"lastUsedAt\": \"\($0)\"," } ?? ""
            return """
                "\(runtime.id)": {"identifier": "\(runtime.id)", "platformIdentifier": "\(runtime.platform)", "version": "\(runtime.version)",
                 \(used) "deletable": \(runtime.deletable), "sizeBytes": 8000000000, "state": "Ready"}
                """
        }
        return "{" + entries.joined(separator: ",") + "}"
    }

    @Test func unusedRuntimesAreOlderOnesNotUsedForThreeMonthsAndNeverTheNewestOfAPlatform() {
        let output = list([
            Fake(id: "A", platform: "com.apple.platform.iphonesimulator", version: "17.5", used: "2026-05-01T10:00:00Z"),
            Fake(id: "B", platform: "com.apple.platform.iphonesimulator", version: "18.0", used: "2026-10-26T11:38:55Z"),
            Fake(id: "C", platform: "com.apple.platform.iphonesimulator", version: "26.5", used: nil),
            Fake(id: "D", platform: "com.apple.platform.watchsimulator", version: "10.0", used: "2026-01-01T10:00:00Z"),
            Fake(id: "E", platform: "com.apple.platform.iphonesimulator", version: "16.4", used: "2026-01-01T10:00:00Z", deletable: false),
        ])
        let unused = SimulatorRuntimes.unused(in: output, now: now)
        #expect(unused?.map(\.id) == ["A"], "B is recent, C is the newest iOS, D the newest watchOS, E cannot be deleted")
        #expect(SimulatorRuntimes.unused(in: "not json", now: now) == nil)
    }

    @Test func checkCountsThemAndRemovesEachWithXcodesOwnCommand() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "remove-unused-simulator-runtimes" })
        let output = list([
            Fake(id: "A", platform: "com.apple.platform.iphonesimulator", version: "17.5", used: "2026-05-01T10:00:00Z"),
            Fake(id: "C", platform: "com.apple.platform.iphonesimulator", version: "26.5", used: nil),
        ])
        let deleted = LockedArray<String>([])
        let remaining = LockedArray<String>([output])
        var env = MaintenanceEnvironment.live
        env.exists = { _ in true }
        env.now = { self.now }
        env.simulatorRuntimes = { remaining.values[0] }
        env.deleteSimulatorRuntime = { id in
            deleted.append(id)
            remaining.set(0, self.list([Fake(id: "C", platform: "com.apple.platform.iphonesimulator", version: "26.5", used: nil)]))
            return true
        }
        #expect(MaintenanceChecks.check(task, env) == .found("1 found"))
        let result = SimulatorRuntimes.remove(taskID: task.id, env)
        #expect(deleted.values == ["A"])
        #expect(result == MaintenanceResult(taskID: task.id, succeeded: true, message: "Freed 8 GB"))
        env.simulatorRuntimes = { nil }
        #expect(MaintenanceChecks.check(task, env) == .skip("Could not list the runtimes"))
    }
}
