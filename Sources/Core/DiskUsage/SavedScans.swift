public import Foundation

/// One folder's items as they were measured, and when.
public struct SavedScan: Codable, Equatable, Sendable {
    public let date: Date
    public let items: [DiskItem]
    /// The folder's own modification date when it was measured: macOS changes it when something is added to the
    /// folder, renamed in it or removed from it.
    public let directoryModificationDate: Date?

    public init(date: Date, items: [DiskItem], directoryModificationDate: Date? = nil) {
        self.date = date
        self.items = items
        self.directoryModificationDate = directoryModificationDate
    }

    public var total: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// Disk Map's last measurement of each folder, kept between launches so the map opens at once and can say what grew.
/// Only sizes are kept, never file contents. The fifty most recently measured folders are kept.
public struct SavedScans: Sendable {
    public let file: URL
    static let limit = 50

    public init(file: URL) { self.file = file }

    /// The app's own store in Application Support.
    public static func standard(home: URL) -> Self {
        Self(file: home.appendingPathComponent("Library/Application Support/GiveMySpaceBack/disk-map.json"))
    }

    public func scan(of folder: URL) -> SavedScan? { all()[key(folder)] }

    public func save(_ items: [DiskItem], of folder: URL, at date: Date = .now) {
        var scans = all()
        scans[key(folder)] = SavedScan(date: date, items: items, directoryModificationDate: Self.modificationDate(of: folder))
        if scans.count > Self.limit {
            for (path, _) in scans.sorted(by: { $0.value.date < $1.value.date }).prefix(scans.count - Self.limit) {
                scans[path] = nil
            }
        }
        write(scans)
    }

    /// Forgets the folder holding `url` and every folder above it: all of them changed size.
    public func forget(above url: URL) {
        let path = key(url)
        let scans = all().filter { !(path == $0.key || path.hasPrefix($0.key == "/" ? "/" : $0.key + "/")) }
        write(scans)
    }

    /// Whether a saved measurement can stand for the folder now: one two weeks old or more,
    /// or from the future, is not used; one whose folder's own date moved by a second or more is shown but measured
    /// again; any other is used as it is.
    public enum Freshness: Equatable, Sendable { case fresh, changed, tooOld }

    public static let longest: TimeInterval = 14 * 86_400

    public func freshness(of saved: SavedScan, folder: URL, now: Date = .now) -> Freshness {
        let age = now.timeIntervalSince(saved.date)
        guard age >= 0, age < Self.longest else { return .tooOld }
        guard let then = saved.directoryModificationDate, let current = Self.modificationDate(of: folder) else { return .changed }
        // Both dates come from the same file system and are stored at full precision, so any difference is a change.
        return abs(current.timeIntervalSince(then)) < 0.001 ? .fresh : .changed
    }

    static func modificationDate(of folder: URL) -> Date? {
        var folder = folder
        folder.removeAllCachedResourceValues()
        return try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func key(_ folder: URL) -> String { folder.standardizedFileURL.path }

    private func all() -> [String: SavedScan] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: SavedScan].self, from: data)) ?? [:]
    }

    private func write(_ scans: [String: SavedScan]) {
        guard let data = try? JSONEncoder().encode(scans) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

/// How a folder's items changed since its last measurement.
public struct Growth: Equatable, Sendable {
    public let since: Date
    /// Bytes added to the folder, negative when it shrank.
    public let total: Int64
    private let changes: [String: Int64]

    public init(since previous: SavedScan, now items: [DiskItem]) {
        let before = Dictionary(previous.items.map { ($0.url.standardizedFileURL.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        since = previous.date
        total = items.reduce(0) { $0 + $1.bytes } - previous.total
        changes = Dictionary(
            items.map { ($0.url.standardizedFileURL.path, $0.bytes - (before[$0.url.standardizedFileURL.path] ?? 0)) },
            uniquingKeysWith: { a, _ in a })
    }

    /// Bytes this item grew by; an item that was not there before grew by all of it.
    public func change(of item: DiskItem) -> Int64 { changes[item.url.standardizedFileURL.path] ?? 0 }

    /// A change is worth showing when it is over 100 MB and over 1% of the folder, as small items are on the map.
    public static func isNotable(_ change: Int64, folderTotal: Int64) -> Bool {
        let size = abs(change)
        return size >= 100_000_000 && Double(size) >= Double(max(folderTotal, 1)) * 0.01
    }
}
