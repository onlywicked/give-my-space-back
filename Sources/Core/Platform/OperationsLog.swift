public import Foundation

/// A plain-text record of everything the app removed, one line each:
/// `date<TAB>area<TAB>action<TAB>bytes<TAB>path`. Kept in ~/Library/Logs, so Console can open it.
public struct OperationsLog: Sendable {
    public struct Entry: Sendable {
        public let area: String
        /// What happened to it, like `deleted`, `trashed` or `uninstalled`.
        public let action: String
        public let bytes: Int64
        public let path: String

        public init(area: String, action: String, bytes: Int64, path: String) {
            self.area = area
            self.action = action
            self.bytes = bytes
            self.path = path
        }
    }

    public let url: URL

    public init(home: URL) {
        url = home.appendingPathComponent("Library/Logs/GiveMySpaceBack/operations.log")
    }

    public func append(_ entries: [Entry], at date: Date = Date()) {
        guard !entries.isEmpty else { return }
        let stamp = date.formatted(.iso8601)
        let text =
            entries.map { entry in
                [stamp, entry.area, entry.action, String(entry.bytes), entry.path].map(Self.oneLine).joined(separator: "\t")
            }
            .joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: url, options: .atomic)
        }
    }

    /// How many lines the log holds: 0 before anything was removed, nil when it exists but cannot be read.
    public func entryCount() -> Int? {
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        return (try? String(contentsOf: url, encoding: .utf8)).map { $0.split(separator: "\n").count }
    }

    /// Everything removed so far, and since when.
    public func totals() -> (bytes: Int64, since: Date?) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return (0, nil) }
        var bytes: Int64 = 0
        var since: Date?
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 4, omittingEmptySubsequences: false)
            guard fields.count == 5, let amount = Int64(fields[3]), let date = try? Date(String(fields[0]), strategy: .iso8601) else {
                continue
            }
            bytes += amount
            if since.map({ date < $0 }) ?? true { since = date }
        }
        return (bytes, since)
    }

    /// Tabs and line breaks would split a line; a path that holds one gets a space instead.
    private static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
    }
}
