public import Foundation
public import Platform

/// One item inside a folder and the space it takes on disk.
public struct DiskItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bytes: Int64
    public let isFolder: Bool
    /// macOS guards this place and the app may not read it: shown, never measured or opened.
    public let needsAccess: Bool
    /// What the list shows, like "Users/you" at the top of the disk; the file name everywhere else.
    public let label: String
    /// False when part of it could not be read, so `bytes` is "at least".
    public let complete: Bool
    /// Its files by kind and by last change, for Disk Map's insights. Nil when it was not read.
    public let profile: SpaceProfile?
    /// macOS keeps this folder closed even with Full Disk Access, so its size cannot be read.
    public let protectedByMacOS: Bool
    /// Sizing stopped at its time limit: `bytes` is "at least", and it is being sized again without one.
    public let stillSizing: Bool

    public init(
        url: URL,
        name: String,
        bytes: Int64,
        isFolder: Bool,
        needsAccess: Bool = false,
        label: String? = nil,
        complete: Bool = true,
        profile: SpaceProfile? = nil,
        protectedByMacOS: Bool = false,
        stillSizing: Bool = false
    ) {
        self.url = url
        self.name = name
        self.bytes = bytes
        self.isFolder = isFolder
        self.needsAccess = needsAccess
        self.label = label ?? name
        self.complete = complete
        self.profile = profile
        self.protectedByMacOS = protectedByMacOS
        self.stillSizing = stillSizing
    }

    private enum CodingKeys: String, CodingKey {
        case url, name, bytes, isFolder, needsAccess, label, complete, profile, protectedByMacOS, stillSizing
    }

    /// Measurements saved before `protectedByMacOS` existed load with it off.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(URL.self, forKey: .url)
        name = try container.decode(String.self, forKey: .name)
        bytes = try container.decode(Int64.self, forKey: .bytes)
        isFolder = try container.decode(Bool.self, forKey: .isFolder)
        needsAccess = try container.decode(Bool.self, forKey: .needsAccess)
        label = try container.decode(String.self, forKey: .label)
        complete = try container.decode(Bool.self, forKey: .complete)
        profile = try container.decodeIfPresent(SpaceProfile.self, forKey: .profile)
        protectedByMacOS = try container.decodeIfPresent(Bool.self, forKey: .protectedByMacOS) ?? false
        stillSizing = try container.decodeIfPresent(Bool.self, forKey: .stillSizing) ?? false
    }
}

/// Measures a folder's items the way `du` does: hard links once, symlinks never followed.
public enum FolderSizes {
    public static func measure(_ folder: URL, access: DiskAccess) -> [DiskItem] {
        let entries = entries(of: folder, access: access)
        let sizes = LockedArray([DiskItem?](repeating: nil, count: entries.count))
        DispatchQueue.concurrentPerform(iterations: entries.count) { index in
            sizes.set(index, item(entries[index], access: access))
        }
        return sizes.values.compactMap { $0 }.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    /// Sizes items on a dedicated queue: sizing blocks on disk I/O and must not tie up Swift's shared thread pool.
    /// Files are sized first so the list fills in at once; folders follow as each finishes.
    /// Each item gets `budget` seconds; one that takes longer arrives as "at least" with `stillSizing` set.
    public static func sizes(
        of entries: [URL],
        access: DiskAccess,
        labels: [URL: String] = [:],
        budget: TimeInterval = .infinity,
        stop: StopSignal = StopSignal(),
        index: DirectoryIndex? = nil
    ) -> AsyncStream<DiskItem> {
        AsyncStream { continuation in
            let queue = OperationQueue()
            queue.name = "space.boyfrom.givemyspaceback.disk-map"
            queue.qualityOfService = .userInitiated
            queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount)
            let ordered = entries.sorted { isFolder($0) ? false : isFolder($1) }
            for url in ordered {
                queue.addOperation {
                    let deadline = budget.isFinite ? Date().addingTimeInterval(budget) : .distantFuture
                    continuation.yield(item(url, access: access, label: labels[url], until: deadline, stop: stop, index: index))
                }
            }
            queue.addBarrierBlock { continuation.finish() }
            // Leaving the stream early also ends the walks already running, not only the ones waiting.
            continuation.onTermination = { termination in
                queue.cancelAllOperations()
                if case .cancelled = termination { stop.stop() }
            }
        }
    }

    public static func isFolder(_ url: URL) -> Bool {
        let resource = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return resource?.isDirectory == true && resource?.isSymbolicLink != true
    }

    /// A guarded folder is never listed: even looking inside makes macOS ask.
    /// The startup disk's top level as a person can act on it: their home first (named "Users/<name>"), then the apps and
    /// shared libraries, Homebrew and hand-installed tools, then other people's home folders. macOS's own areas
    /// (/System, /private, /usr/bin and the like) and other volumes are left out, as System Settings does.
    public static func wholeDiskEntries(volume: URL = URL(fileURLWithPath: "/"), home: URL) -> [(url: URL, name: String)] {
        let fm = FileManager.default
        func exists(_ relative: String) -> URL? {
            let url = volume.appendingPathComponent(relative)
            return fm.fileExists(atPath: url.path) ? url : nil
        }
        var entries: [(url: URL, name: String)] = []
        let homeURL = home.standardizedFileURL
        entries.append((homeURL, "Users/\(homeURL.lastPathComponent)"))
        for relative in ["Applications", "Library", "opt/homebrew", "usr/local"] {
            if let url = exists(relative) { entries.append((url, relative)) }
        }
        let users = (try? fm.contentsOfDirectory(at: volume.appendingPathComponent("Users"), includingPropertiesForKeys: nil)) ?? []
        for user in users.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
        where user.standardizedFileURL != homeURL && !user.lastPathComponent.hasPrefix(".") {
            entries.append((user, "Users/\(user.lastPathComponent)"))
        }
        return entries
    }

    /// Whether the folder can be opened for reading.
    static func opens(_ folder: URL) -> Bool {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    public static func entries(of folder: URL, access: DiskAccess) -> [URL] {
        guard !access.needsPermission(folder) else { return [] }
        return
            (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])) ?? []
    }

    public static func item(
        _ url: URL,
        access: DiskAccess,
        label: String? = nil,
        until deadline: Date = .distantFuture,
        stop: StopSignal? = nil,
        index: DirectoryIndex? = nil
    ) -> DiskItem {
        if access.needsPermission(url) {
            return DiskItem(url: url, name: url.lastPathComponent, bytes: 0, isFolder: true, needsAccess: true, label: label)
        }
        if access.fullDiskAccess, isFolder(url), !opens(url) {
            return DiskItem(
                url: url, name: url.lastPathComponent, bytes: 0, isFolder: true, label: label, complete: false, protectedByMacOS: true)
        }
        // The folders inside are kept as the walk leaves each one, so opening one later needs no walk.
        var found: [String: DirectoryIndex.Entry] = [:]
        let (measured, profile) = Sizer.profile(
            url, until: deadline, stop: stop, skip: { access.needsPermission($0) },
            folders: index.map { _ in
                { folder in
                    guard folder.bytes >= DirectoryIndex.smallest else { return }
                    found[folder.path] = .init(bytes: folder.bytes, complete: folder.complete, profile: folder.profile)
                }
            }, smallestFolder: DirectoryIndex.smallest)
        index?.record(found)
        return DiskItem(
            url: url, name: url.lastPathComponent, bytes: measured.bytes, isFolder: isFolder(url), label: label,
            complete: measured.complete,
            profile: profile,
            stillSizing: measured.timedOut
        )
    }
}
