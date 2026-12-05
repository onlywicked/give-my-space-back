import Foundation
public import Platform
import os

/// The sizes of folders measured inside the items Disk Map sized, kept for the session, so opening one shows its
/// folders at once instead of walking them again. Only folders of 10 MB or more are kept: a
/// smaller one is quick to walk, and a large disk has a great many of them.
public final class DirectoryIndex: Sendable {
    public struct Entry: Equatable, Sendable {
        public let bytes: Int64
        public let complete: Bool
        public let profile: SpaceProfile

        public init(bytes: Int64, complete: Bool, profile: SpaceProfile) {
            self.bytes = bytes
            self.complete = complete
            self.profile = profile
        }
    }

    public static let smallest: Int64 = 10_000_000
    private let entries = OSAllocatedUnfairLock<[String: Entry]>(initialState: [:])

    public init() {}

    public func record(_ found: [String: Entry]) {
        let kept = found.filter { $0.value.bytes >= Self.smallest }
        guard !kept.isEmpty else { return }
        entries.withLock { $0.merge(kept) { _, new in new } }
    }

    public func entry(for path: String) -> Entry? { entries.withLock { $0[path] } }

    public func removeAll() { entries.withLock { $0.removeAll() } }

    /// Takes a folder and everything in it out, and its size off each folder above it that is kept.
    public func remove(_ path: String) {
        entries.withLock { all in
            guard let removed = all[path] else {
                for key in all.keys where key.hasPrefix(path + "/") { all[key] = nil }
                return
            }
            for key in all.keys where key == path || key.hasPrefix(path + "/") { all[key] = nil }
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if let above = all[parent] {
                    all[parent] = Entry(bytes: max(0, above.bytes - removed.bytes), complete: above.complete, profile: above.profile)
                }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
    }
}
