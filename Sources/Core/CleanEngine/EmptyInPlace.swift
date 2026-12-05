import Darwin
import Foundation
import Platform

extension Remover {
    /// Empties a file an app may still be writing, like a live log, where it is: its length goes to zero and the app keeps
    /// its place to write to. Only a regular file that is still the one scanned is emptied, opened without following a
    /// symlink.
    func empty(_ finding: Finding, at url: URL, bytes: Int64) -> RemovalOutcome {
        let descriptor = open(url.path, O_WRONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return skipped(finding, "could not open it") }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino)) == finding.identity
        else { return skipped(finding, "changed since the scan; scan again") }
        guard ftruncate(descriptor, 0) == 0 else { return skipped(finding, "could not empty it") }
        return emptied(finding, bytes: bytes, dryRun: false)
    }

    func emptied(_ finding: Finding, bytes: Int64, dryRun: Bool) -> RemovalOutcome {
        RemovalOutcome(
            findingID: finding.id, path: finding.path, status: .emptied, reason: nil, trashURL: nil, bytesFreedNow: bytes, dryRun: dryRun)
    }

    private func skipped(_ finding: Finding, _ reason: String) -> RemovalOutcome {
        RemovalOutcome(
            findingID: finding.id, path: finding.path, status: .skipped, reason: reason, trashURL: nil, bytesFreedNow: 0, dryRun: false)
    }
}
