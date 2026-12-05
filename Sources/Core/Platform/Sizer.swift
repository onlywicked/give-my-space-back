import Darwin
public import Foundation

public enum Sizer {
    /// Bytes actually allocated on disk (like `du`): never follows symlinks, counts hard-linked files once.
    /// With `access`, folders the app may not read are left out without being opened, so macOS shows no prompt.
    public static func allocatedBytes(of url: URL, skipping access: DiskAccess? = nil) -> Int64 {
        allocatedBytes(of: url) { folder in access.map { !$0.mayMeasure(folder) } ?? false }
    }

    /// Like `allocatedBytes(of:skipping:)`, leaving out every folder `skip` returns true for, without opening it.
    public static func allocatedBytes(of url: URL, skip: (URL) -> Bool) -> Int64 { measure(url, skip: skip).bytes }

    /// A size and whether all of it could be read. `complete` is false when a folder inside could not be opened or was
    /// skipped, so the size is "at least" this much.
    public struct Measurement: Equatable, Sendable {
        public let bytes: Int64
        public let complete: Bool
        /// The walk stopped at its deadline, so there is more to count.
        public var timedOut = false
    }

    public static func measure(_ url: URL, skipping access: DiskAccess? = nil) -> Measurement {
        measure(url) { folder in access.map { !$0.mayMeasure(folder) } ?? false }
    }

    public static func measure(_ url: URL, skip: (URL) -> Bool) -> Measurement { walk(url, skip: skip, until: .distantFuture, visit: nil) }

    /// Like `measure(_:skip:)`, stopping at `deadline`, or when `stop` is given, with what it counted so far.
    public static func measure(_ url: URL, until deadline: Date, stop: StopSignal? = nil, skip: (URL) -> Bool) -> Measurement {
        walk(url, skip: skip, until: deadline, stop: stop, visit: nil)
    }

    /// A size, plus the bytes of its files by kind and by last change. Disk Map's insights come from this walk.
    /// A size, plus the bytes of its files by kind and by last change. Disk Map's insights come from this walk. With
    /// `folders`, each folder inside is reported when the walk leaves it, with its own size, whether all of it was read,
    /// and its profile, so opening it later needs no walk; nothing is reported when the walk stops early.
    public static func profile(
        _ url: URL,
        now: Date = Date(),
        until deadline: Date = .distantFuture,
        stop: StopSignal? = nil,
        skip: (URL) -> Bool,
        folders: ((MeasuredFolder) -> Void)? = nil,
        smallestFolder: Int64 = 0
    ) -> (Measurement, SpaceProfile) {
        var profile = SpaceProfile()
        // The outermost package or kind folder decides for everything inside it, like a clip inside an app.
        var folderKind: (kind: FileKind, level: Int)?
        var open = FolderStack(report: folders, smallest: smallestFolder)
        let measured = walk(url, skip: skip, until: deadline, stop: stop) { entry, bytes in
            let info = Int32(entry.pointee.fts_info)
            let level = Int(entry.pointee.fts_level)
            if bytes == leftOutMarker {
                open.markIncomplete()
                return
            }
            let name = String(cString: entryName(entry))
            if info == FTS_D {
                if folderKind == nil, let kind = FileKind.ofFolder(name) { folderKind = (kind, level) }
                open.enter(
                    String(cString: entry.pointee.fts_path),
                    ownBytes: entry.pointee.fts_statp.map { Int64($0.pointee.st_blocks) * 512 } ?? 0)
                return
            }
            if info == FTS_DP {
                if folderKind?.level == level { folderKind = nil }
                open.leave()
                return
            }
            guard let st = entry.pointee.fts_statp else { return }
            let changed = Date(timeIntervalSince1970: TimeInterval(st.pointee.st_mtimespec.tv_sec))
            let kind = folderKind?.kind ?? FileKind.ofFile(name)
            let age = ChangeAge.of(changed, now: now)
            profile.add(bytes, kind: kind, age: age, changed: changed)
            open.add(bytes, kind: kind, age: age, changed: changed)
        }
        if !measured.timedOut { open.flush() }
        return (measured, profile)
    }

    /// Passed to the walk's visitor for a folder it could not or may not read.
    static let leftOutMarker: Int64 = -1

    /// The bytes an entry adds, or nil for one that adds none: not a file, folder or link, or a hard link already
    /// counted.
    private static func counted(_ entry: UnsafeMutablePointer<FTSENT>, kind: Int32, seen: inout Set<UInt64>) -> Int64? {
        guard kind == FTS_F || kind == FTS_SL || kind == FTS_SLNONE || kind == FTS_DEFAULT || kind == FTS_D,
            let st = entry.pointee.fts_statp
        else { return nil }
        if st.pointee.st_nlink > 1 && kind != FTS_D, !seen.insert(UInt64(st.pointee.st_ino)).inserted { return nil }
        return Int64(st.pointee.st_blocks) * 512
    }

    enum LeftOut { case onlyInTheCloud, notReadable }

    /// Why a folder is not opened: macOS keeps it only in the cloud, so it has nothing on this Mac and opening it would
    /// download its list; or `skip` says the app may not read it. Nil when it is opened.
    private static func leftOut(_ entry: UnsafeMutablePointer<FTSENT>, skip: (URL) -> Bool) -> LeftOut? {
        if let st = entry.pointee.fts_statp, isDataless(flags: st.pointee.st_flags) { return .onlyInTheCloud }
        // A walk can meet millions of folders on a background thread, so each check's objects go right away.
        guard entry.pointee.fts_level > 0 else { return nil }
        return autoreleasepool { skip(URL(fileURLWithPath: String(cString: entry.pointee.fts_path))) } ? .notReadable : nil
    }

    /// Whether a file's flags say its contents are only in the cloud.
    static func isDataless(flags: UInt32) -> Bool { flags & UInt32(SF_DATALESS) != 0 }

    /// The name of an entry: the last `fts_namelen` bytes of its path.
    private static func entryName(_ entry: UnsafeMutablePointer<FTSENT>) -> UnsafePointer<CChar> {
        UnsafePointer(entry.pointee.fts_path).advanced(by: Int(entry.pointee.fts_pathlen) - Int(entry.pointee.fts_namelen))
    }

    /// Walks `url` once. `visit` sees every folder on the way in and out, and every counted file with its bytes.
    private static func walk(
        _ url: URL,
        skip: (URL) -> Bool,
        until deadline: Date,
        stop: StopSignal? = nil,
        visit: ((UnsafeMutablePointer<FTSENT>, Int64) -> Void)?
    ) -> Measurement {
        if skip(url) { return Measurement(bytes: 0, complete: false) }
        let path = url.path
        var info = stat()
        guard lstat(path, &info) == 0 else { return Measurement(bytes: 0, complete: false) }
        if (info.st_mode & S_IFMT) != S_IFDIR, visit == nil { return Measurement(bytes: Int64(info.st_blocks) * 512, complete: true) }

        var complete = true
        var total: Int64 = 0
        var seen = Set<UInt64>()
        let cPath = strdup(path)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let stream = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return Measurement(bytes: 0, complete: false)
        }
        defer { fts_close(stream) }
        var read = 0
        while let entry = fts_read(stream) {
            // Checked every few thousand entries: reading the clock on each would slow the walk.
            read += 1
            if read % 2048 == 1, Date() > deadline || stop?.isStopped == true {
                return Measurement(bytes: total, complete: false, timedOut: true)
            }
            let kind = Int32(entry.pointee.fts_info)
            if kind == FTS_D, let left = leftOut(entry, skip: skip) {
                fts_set(stream, entry, FTS_SKIP)
                if left == .notReadable {
                    complete = false
                    visit?(entry, leftOutMarker)
                }
                continue
            }
            if kind == FTS_DNR || kind == FTS_ERR || kind == FTS_NS {
                complete = false
                visit?(entry, leftOutMarker)
            }
            if kind == FTS_DP {
                visit?(entry, 0)
                continue
            }
            guard let bytes = counted(entry, kind: kind, seen: &seen) else { continue }
            total += bytes
            visit?(entry, kind == FTS_D ? 0 : bytes)
        }
        return Measurement(bytes: total, complete: complete)
    }
}

/// A folder inside a walk: its own size, whether all of it was read, and its files by kind and age.
public struct MeasuredFolder: Sendable {
    public let path: String
    public var bytes: Int64
    public var complete = true
    public var profile = SpaceProfile()
}

/// The folders a walk is inside, each adding up its own size and profile, reported as the walk leaves it.
struct FolderStack {
    private var stack: [MeasuredFolder] = []
    private var done: [MeasuredFolder] = []
    let report: ((MeasuredFolder) -> Void)?
    /// Folders smaller than this are added to the one above them but not kept: a disk has millions of them.
    let smallest: Int64

    init(report: ((MeasuredFolder) -> Void)?, smallest: Int64 = 0) {
        self.report = report
        self.smallest = smallest
    }

    mutating func enter(_ path: String, ownBytes: Int64) {
        guard report != nil else { return }
        stack.append(MeasuredFolder(path: path, bytes: ownBytes))
    }

    mutating func add(_ bytes: Int64, kind: FileKind, age: ChangeAge, changed: Date) {
        guard report != nil, !stack.isEmpty else { return }
        stack[stack.count - 1].bytes += bytes
        stack[stack.count - 1].profile.add(bytes, kind: kind, age: age, changed: changed)
    }

    mutating func markIncomplete() {
        guard report != nil, !stack.isEmpty else { return }
        stack[stack.count - 1].complete = false
    }

    mutating func leave() {
        guard report != nil, let folder = stack.popLast() else { return }
        if !stack.isEmpty {
            stack[stack.count - 1].bytes += folder.bytes
            stack[stack.count - 1].profile += folder.profile
            if !folder.complete { stack[stack.count - 1].complete = false }
        }
        // Held until the walk ends: a walk that stops early reports nothing, so no folder is kept with part of its size.
        if folder.bytes >= smallest { done.append(folder) }
    }

    func flush() { for folder in done { report?(folder) } }
}
