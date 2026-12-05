public import Foundation
public import Platform

/// What uses the startup disk, by category, for the storage bar. Measured during a scan and kept for next time.
public struct StorageBreakdown: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case projects, library, aiTools, apps, documents, other
    }

    public struct Part: Codable, Equatable, Sendable {
        public let kind: Kind
        public let bytes: Int64

        public init(kind: Kind, bytes: Int64) {
            self.kind = kind
            self.bytes = bytes
        }
    }

    public let total: Int64
    public let free: Int64
    /// Largest first; `other` is what is left of the used space.
    public let parts: [Part]
    /// False when places were left out for lack of Disk Access; their space is inside `other`.
    public let complete: Bool
    public let measuredAt: Date

    public init(total: Int64, free: Int64, parts: [Part], complete: Bool, measuredAt: Date) {
        self.total = total
        self.free = free
        self.parts = parts
        self.complete = complete
        self.measuredAt = measuredAt
    }

    public var used: Int64 { total - free }

    /// Folders under the home that AI tools fill: chats, models, worktrees and their own caches.
    static let aiToolFolders = [
        ".claude", ".codex", ".cursor", ".gemini", ".herdr", ".lmstudio", ".ollama", ".cache/huggingface", ".cache/lm-studio",
        ".local/share/claude",
    ]

    /// Where each category lives on this Mac.
    public struct Places: Sendable {
        public let home: URL
        public let applicationFolders: [URL]
        public let projectRoots: [URL]

        public init(home: URL, applicationFolders: [URL], projectRoots: [URL]) {
            self.home = home.standardizedFileURL
            self.applicationFolders = applicationFolders.map(\.standardizedFileURL)
            self.projectRoots = projectRoots.map(\.standardizedFileURL)
        }

        /// The system and personal Applications folders.
        public static func standard(home: URL, projectRoots: [URL]) -> Self {
            Self(
                home: home, applicationFolders: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")],
                projectRoots: projectRoots)
        }
    }

    /// Measures one category per place, never counting a folder twice and never opening a guarded place.
    public static func measure(_ places: Places, access: DiskAccess, used: Int64, free: Int64) -> Self {
        let home = places.home
        let applicationFolders = places.applicationFolders
        let roots = places.projectRoots
        let ai = aiToolFolders.map { home.appendingPathComponent($0) }
        let claimed = Set((roots + ai + applicationFolders).map(\.path))
        let places: [(Kind, [URL])] = [
            (.apps, applicationFolders),
            (.projects, roots),
            (.aiTools, ai),
            (.library, [home.appendingPathComponent("Library")]),
            (.documents, ["Documents", "Desktop", "Downloads"].map { home.appendingPathComponent($0) }),
        ]
        let measured = LockedArray([Part?](repeating: nil, count: places.count))
        DispatchQueue.concurrentPerform(iterations: places.count) { index in
            let (kind, urls) = places[index]
            let readable = urls.filter { !access.needsPermission($0) && FileManager.default.fileExists(atPath: $0.path) }
            guard !readable.isEmpty || kind != .documents else { return }
            let bytes = readable.reduce(Int64(0)) { total, url in
                // A place claimed by another category (a project folder inside Documents) is counted only there.
                total
                    + Sizer.allocatedBytes(of: url) { inner in
                        access.needsPermission(inner)
                            || (inner.standardizedFileURL.path != url.standardizedFileURL.path
                                && claimed.contains(inner.standardizedFileURL.path))
                    }
            }
            measured.set(index, Part(kind: kind, bytes: bytes))
        }
        var parts = measured.values.compactMap { $0 }
        let known = parts.reduce(0) { $0 + $1.bytes }
        parts.append(Part(kind: .other, bytes: max(0, used - known)))
        return Self(
            total: used + free,
            free: free,
            parts: parts.sorted { ($0.kind == .other ? 1 : 0, -$0.bytes) < ($1.kind == .other ? 1 : 0, -$1.bytes) },
            complete: access.fullDiskAccess,
            measuredAt: Date()
        )
    }

    /// The startup disk's used and free space, as Finder reports it.
    public static func startupDisk() -> (used: Int64, free: Int64) {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
        ])
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let free = values?.volumeAvailableCapacityForImportantUsage ?? 0
        return (max(0, total - free), free)
    }

    public static let defaultCacheURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/GiveMySpaceBack/storage.json")

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) -> Self? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Self.self, from: data)
    }
}
