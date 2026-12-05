import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

func git(_ args: [String], in dir: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments =
        ["-C", dir.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + args
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
}

@Suite struct GuardTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86_400

    private func state(cwds: [URL] = [], apps: Set<String> = []) -> FixedSystemState {
        FixedSystemState(workingDirectories: cwds, bundleIDs: apps, now: now)
    }

    @Test func linkedFromKeepsWhatASymlinkPointsInto() throws {
        let home = try TempDir()
        let current = try home.write(".local/share/claude/versions/2.1.300", "binary")
        try home.write(".local/share/claude/versions/2.1.332", "binary")
        try home.mkdir(".local/bin")
        try FileManager.default.createSymbolicLink(at: home.path(".local/bin/claude"), withDestinationURL: current)
        let guards: [GuardSpec] = [.linkedFrom("~/.local/bin/claude")]

        let linked = Candidate(url: current, projectRoot: nil)
        let other = Candidate(url: home.path(".local/share/claude/versions/2.1.332"), projectRoot: nil)

        #expect(Guards.keepReason(for: linked, guards: guards, state: state(), home: home.url) == .linkedFrom)
        #expect(Guards.keepReason(for: other, guards: guards, state: state(), home: home.url) == nil)
    }

    @Test func gitTrackedKeepsTrackedFolder() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        try home.write("code/site/dist/app.js")
        try git(["init", "-q"], in: project)
        try git(["add", "dist/app.js"], in: project)
        try git(["commit", "-q", "-m", "x"], in: project)
        let candidate = Candidate(url: home.path("code/site/dist"), projectRoot: project)

        #expect(Guards.keepReason(for: candidate, guards: [.gitTracked], state: state()) == .gitTracked)
    }

    @Test func gitIgnoredFolderIsNotKept() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        try home.write("code/site/.gitignore", ".next/\n")
        try home.write("code/site/.next/cache/a")
        try git(["init", "-q"], in: project)
        try git(["add", ".gitignore"], in: project)
        try git(["commit", "-q", "-m", "x"], in: project)
        let candidate = Candidate(url: home.path("code/site/.next"), projectRoot: project)

        #expect(Guards.keepReason(for: candidate, guards: [.gitTracked], state: state()) == nil)
    }

    @Test func gitTrackedOutsideRepoIsNotKept() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        try home.write("code/site/.next/a")
        let candidate = Candidate(url: home.path("code/site/.next"), projectRoot: project)

        #expect(Guards.keepReason(for: candidate, guards: [.gitTracked], state: state()) == nil)
    }

    @Test func inUseKeepsWhenCwdInsideProject() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        let candidate = Candidate(url: home.path("code/site/.next"), projectRoot: project)

        #expect(Guards.keepReason(for: candidate, guards: [.inUse], state: state(cwds: [project.appendingPathComponent("src")])) == .inUse)
        #expect(Guards.keepReason(for: candidate, guards: [.inUse], state: state(cwds: [home.path("code/other")])) == nil)
        #expect(Guards.keepReason(for: candidate, guards: [.inUse], state: state(cwds: [home.path("code/site-two")])) == nil)
    }

    @Test func openedWithinUsesNewestSibling() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        try home.write("code/site/package.json", modified: now.addingTimeInterval(-30 * day))
        try home.write("code/site/src", modified: now.addingTimeInterval(-2 * day))
        try home.write("code/site/node_modules/x", modified: now)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: home.path("code/site/node_modules").path)
        let candidate = Candidate(url: home.path("code/site/node_modules"), projectRoot: project)

        let week = try RuleDuration(parsing: "7d")
        let oneDay = try RuleDuration(parsing: "1d")
        #expect(Guards.keepReason(for: candidate, guards: [.openedWithin(week)], state: state()) == .openedWithin)
        #expect(Guards.keepReason(for: candidate, guards: [.openedWithin(oneDay)], state: state()) == nil)
    }

    @Test func openedWithinIgnoresGitFolder() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        try home.write("code/site/package.json", modified: now.addingTimeInterval(-30 * day))
        try home.write("code/site/.git/FETCH_HEAD", modified: now)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: home.path("code/site/.git").path)
        let candidate = Candidate(url: home.path("code/site/node_modules"), projectRoot: project)

        #expect(Guards.keepReason(for: candidate, guards: [.openedWithin(try RuleDuration(parsing: "7d"))], state: state()) == nil)
    }

    @Test func openedWithinForPathsUsesOwnChildren() throws {
        let home = try TempDir()
        try home.write("Library/Caches/x/a", modified: now.addingTimeInterval(-1 * day))
        let candidate = Candidate(url: home.path("Library/Caches/x"), projectRoot: nil)

        #expect(
            Guards.keepReason(for: candidate, guards: [.openedWithin(try RuleDuration(parsing: "7d"))], state: state()) == .openedWithin)
    }

    @Test func appRunningKeeps() throws {
        let candidate = Candidate(url: URL(fileURLWithPath: "/tmp/x"), projectRoot: nil)
        #expect(Guards.keepReason(for: candidate, guards: [.appRunning(bundleID: "com.x")], state: state(apps: ["com.x"])) == .appRunning)
        #expect(Guards.keepReason(for: candidate, guards: [.appRunning(bundleID: "com.x")], state: state(apps: ["com.y"])) == nil)
    }

    @Test func firstMatchingGuardWins() throws {
        let home = try TempDir()
        let project = try home.mkdir("code/site")
        let candidate = Candidate(url: home.path("code/site/.next"), projectRoot: project)

        let reason = Guards.keepReason(
            for: candidate,
            guards: [.appRunning(bundleID: "com.x"), .inUse],
            state: state(cwds: [project], apps: ["com.x"])
        )
        #expect(reason == .appRunning)
    }
}
