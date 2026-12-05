package import Foundation
import Platform

/// The real admin helper, run as the current user on a test's own folders: `root` stands for `/` and `home` for the
/// account's home. Removals happen there; commands that would change the Mac are only printed (`RUN …`). Keeps every
/// command it was given.
package final class HelperShell: AdminShell, @unchecked Sendable {
    package private(set) var commands: [[String]] = []
    /// How many times it was asked to run commands: each time is at most one password prompt.
    package private(set) var runs = 0
    let root: URL
    let home: URL

    package init(root: URL, home: URL) {
        self.root = root
        self.home = home
    }

    package func run(_ commands: [[String]]) -> String? {
        self.commands += commands
        runs += 1
        return commands.map { Self.helper($0, root: root, home: home) }.joined()
    }

    /// What one helper command prints, run as the current user.
    package static func helper(_ command: [String], root: URL, home: URL) -> String {
        let spelled = PathSafety.privateSpelling(root.standardizedFileURL.pathComponents)
        let environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GMSB_ADMIN_ROOT": NSString.path(withComponents: spelled),
            "GMSB_ADMIN_HOME": home.path,
        ]
        return ProcessRunner.run("/bin/bash", ["-c", AdminHelper.script, "gmsb-admin"] + command, environment: environment)?.output ?? ""
    }
}
