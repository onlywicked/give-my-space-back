import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct GitTests {
    @Test func gitRunsNoHooksAndNoFsmonitor() throws {
        let dir = try TempDir()
        let repo = try dir.mkdir("repo")
        _ = ProcessRunner.run("/usr/bin/git", ["-C", repo.path, "init", "-q"])
        let marker = dir.path("fsmonitor-ran")
        let script = try dir.write("monitor.sh", "#!/bin/sh\ntouch \(marker.path)\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        _ = ProcessRunner.run("/usr/bin/git", ["-C", repo.path, "config", "core.fsmonitor", script.path])

        let result = Git.run(in: repo, ["status", "--porcelain"])

        #expect(result?.status == 0)
        #expect(!FileManager.default.fileExists(atPath: marker.path), "git ran the repository's fsmonitor hook")
    }

    @Test func gitEnvironmentTurnsOffLocksPromptsAndLazyFetch() {
        #expect(Git.environment["GIT_OPTIONAL_LOCKS"] == "0")
        #expect(Git.environment["GIT_TERMINAL_PROMPT"] == "0")
        #expect(Git.environment["GIT_NO_LAZY_FETCH"] == "1")
        #expect(Git.safetyArguments == ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"])
    }
}
