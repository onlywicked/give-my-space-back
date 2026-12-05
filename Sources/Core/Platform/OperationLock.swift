public import Foundation

/// One removal at a time across the app and the `gmsb` CLI: an exclusive `flock` on a file every
/// process opens. A second removal is turned away, never queued, so nothing moves while another tab or the CLI works.
public struct OperationLock: Sendable {
    public enum Result<T> {
        case done(T)
        /// Another removal holds the lock; the name it gave, like "Clean".
        case busy(String)
    }

    public let url: URL

    public init(url: URL) { self.url = url }

    /// The lock for removals in `home`, in GiveMySpaceBack's support folder there.
    public init(home: URL) {
        self.init(url: home.appendingPathComponent("Library/Application Support/GiveMySpaceBack/operation.lock"))
    }

    /// The lock for the person running this process.
    public static var forCurrentUser: Self { Self(home: FileManager.default.homeDirectoryForCurrentUser) }

    /// Runs `body` holding the lock, or returns `.busy` without running it. Every call opens its own descriptor, so a
    /// nested call in the same process is turned away too.
    public func run<T>(_ name: String, _ body: () throws -> T) rethrows -> Result<T> {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Never through a link: a lock file swapped for a symlink must not truncate whatever it points at.
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { return .busy("an unreadable lock at \(url.path)") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return .busy(holder(of: descriptor)) }
        defer { flock(descriptor, LOCK_UN) }
        ftruncate(descriptor, 0)
        _ = name.withCString { write(descriptor, $0, strlen($0)) }
        return .done(try body())
    }

    private func holder(of descriptor: Int32) -> String {
        var buffer = [UInt8](repeating: 0, count: 256)
        let count = pread(descriptor, &buffer, buffer.count, 0)
        let name = count > 0 ? String(decoding: buffer[..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return name.isEmpty ? "another process" : name
    }
}

extension OperationLock.Result: Sendable where T: Sendable {}
