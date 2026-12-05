package import Foundation

/// Runs git for reading a repository's state with no side effects: no hooks or fsmonitor daemon run, no optional
/// index locks are taken, nothing is fetched for a partial clone, and git never waits for a password.
package enum Git {
    package static let environment = ["GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1"]
    package static let safetyArguments = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"]

    package static func run(in dir: URL, _ args: [String]) -> ProcessRunner.Result? {
        let merged = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        return ProcessRunner.run("/usr/bin/git", safetyArguments + ["-C", dir.path] + args, environment: merged)
    }
}
