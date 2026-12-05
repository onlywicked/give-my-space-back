import Foundation
import Platform
import TestSupport
import Testing

@testable import Maintenance

@Suite struct PackageStoresTests {
    private func env(npm: Bool = true, pnpm: Bool = true, running: [String] = []) -> MaintenanceEnvironment {
        var env = MaintenanceEnvironment.live
        env.locateCommand = { name in
            (name == "npm" && npm) || (name == "pnpm" && pnpm) ? "/fake/bin/\(name)" : nil
        }
        env.runningCommandLines = { running }
        env.packageCache = { _ in nil }
        env.runPackageCommand = { _, _ in false }
        return env
    }

    @Test func checkNamesTheToolsItWouldAskAndIsNeverRecommended() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "prune-package-caches" })
        #expect(MaintenanceChecks.check(task, env()) == .ready(note: "npm and pnpm"))
        #expect(MaintenanceChecks.check(task, env(pnpm: false)) == .ready(note: "npm"))
        #expect(MaintenanceChecks.check(task, env(npm: false, pnpm: false)) == .skip("Not available on this Mac"))
    }

    @Test func waitsWhileNpmOrPnpmIsWorkingButNotForServersNpxStarted() throws {
        let task = try #require(MaintenanceTask.all.first { $0.id == "prune-package-caches" })
        let servers = ["npm exec rea-agents@6.7.0 mcp", "node /Users/me/.npm/_npx/a1/node_modules/.bin/rea mcp"]
        #expect(MaintenanceChecks.check(task, env(running: servers)) == .ready(note: "npm and pnpm"))
        let installing = servers + ["node /Users/me/.n/lib/node_modules/npm/bin/npm-cli.js install"]
        #expect(MaintenanceChecks.check(task, env(running: installing)) == .skip("Wait for npm to finish"))
        #expect(MaintenanceChecks.check(task, env(running: ["/Users/me/Library/pnpm/pnpm install"])) == .skip("Wait for pnpm to finish"))
    }

    @Test func runsEachToolsOwnCommandAndSaysHowMuchItsCacheShrank() throws {
        let temp = try TempDir()
        _ = try temp.write("npm/content/a", String(repeating: "x", count: 2_000_000))
        let pnpmFile = try temp.write("pnpm/v11/files/b", String(repeating: "x", count: 1_000_000))
        let ran = LockedArray<[String]>([])
        var env = env()
        let root = temp.url
        env.packageCache = { root.appendingPathComponent($0) }
        env.runPackageCommand = { command, arguments in
            ran.append([command] + arguments)
            if command.hasSuffix("pnpm") { try? FileManager.default.removeItem(at: pnpmFile) }
            return true
        }

        let result = PackageStores.prune(taskID: "prune-package-caches", env)
        #expect(ran.values == [["/fake/bin/npm", "cache", "verify"], ["/fake/bin/pnpm", "store", "prune"]])
        #expect(result.succeeded)
        #expect(result.message?.hasPrefix("Freed ") == true, "pnpm's store shrank by a megabyte")
    }

    @Test func stopsAtTheFirstToolThatFails() {
        let ran = LockedArray<String>([])
        var env = env()
        env.runPackageCommand = { command, _ in
            ran.append(command)
            return false
        }
        let result = PackageStores.prune(taskID: "prune-package-caches", env)
        #expect(result == MaintenanceResult(taskID: "prune-package-caches", succeeded: false, message: "npm could not clean its cache"))
        #expect(ran.values == ["/fake/bin/npm"])
    }
}
