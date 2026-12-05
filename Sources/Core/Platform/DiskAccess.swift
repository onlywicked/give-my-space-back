import Darwin
public import Foundation

/// Which places macOS guards with a privacy prompt, and whether this app may read them.
/// Without Full Disk Access the app never reads a guarded place, so macOS never interrupts with a prompt.
public struct DiskAccess: Sendable, Equatable {
    public let home: URL
    public let fullDiskAccess: Bool
    /// The guarded and cloud folders as full paths, worked out once: a disk walk asks about every folder it meets.
    private let guardedPaths: [String]
    private let cloudPaths: [String]
    private let iCloudTrashPath: String
    private let iCloudDrivePath: String

    public init(home: URL, fullDiskAccess: Bool) {
        let home = home.standardizedFileURL
        self.home = home
        self.fullDiskAccess = fullDiskAccess
        guardedPaths = Self.guarded.map { home.path + "/" + $0 }
        cloudPaths = Self.cloud.map { home.path + "/" + $0 }
        iCloudTrashPath = home.path + "/" + PathSafety.iCloudTrash
        iCloudDrivePath = home.path + "/Library/Mobile Documents"
    }

    /// The current state of this Mac, probed without a prompt.
    public static func current(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Self {
        Self(home: home, fullDiskAccess: probeFullDiskAccess())
    }

    /// Reading the privacy database needs Full Disk Access and fails quietly without it: macOS shows no prompt for it.
    public static func probeFullDiskAccess() -> Bool { probeState() == .granted }

    public enum State: Sendable { case granted, missing, unknown }

    /// Granted when the privacy database opens, missing when macOS refuses it, and unknown when it fails for another
    /// reason, like the file being missing: then some folders may be skipped without the app being told.
    public static func probeState(path: String = "/Library/Application Support/com.apple.TCC/TCC.db") -> State {
        let descriptor = open(path, O_RDONLY)
        if descriptor >= 0 {
            close(descriptor)
            return .granted
        }
        return errno == EPERM || errno == EACCES ? .missing : .unknown
    }

    /// Folders macOS asks about before an app may read them: other apps' data, personal data, and the folders in the Dock.
    static let guarded = [
        "Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages", "Library/Safari",
        "Library/Calendars", "Library/Reminders", "Library/HomeKit", "Library/Suggestions", "Library/Cookies",
        "Library/Accounts", "Library/IdentityServices", "Library/Metadata/CoreSpotlight", "Library/Application Support/AddressBook",
        "Library/Application Support/CallHistoryDB", "Library/Application Support/com.apple.TCC", "Desktop", "Documents", "Downloads",
        "Library/Photos", ".Trash", "Library/Application Support/MobileSync",
    ]

    /// Cloud folders: their files may live only online, and reading them asks the cloud app for access.
    static let cloud = ["Library/CloudStorage", "Library/Mobile Documents"]

    /// iCloud Drive's Trash is a cloud folder too, but with Full Disk Access it is read like any other: emptying it is a
    /// Clean item.
    public func needsPermission(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let readableTrash = fullDiskAccess && Self.isInside(path, any: [iCloudTrashPath])
        return (Self.isInside(path, any: cloudPaths) && !readableTrash) || Self.isMediaLibrary(path)
            || (!fullDiskAccess && (Self.isInside(path, any: guardedPaths) || Self.isPhotoLibrary(path)))
    }

    /// Whether a size may count what is inside `url`. With Full Disk Access that includes iCloud Drive, whose files on
    /// this Mac are counted without opening any folder macOS keeps only in the cloud; Disk Map still never lists it.
    public func mayMeasure(_ url: URL) -> Bool {
        if !needsPermission(url) { return true }
        let path = url.standardizedFileURL.path
        return fullDiskAccess && Self.isInside(path, any: [iCloudDrivePath]) && !Self.isMediaLibrary(path) && !Self.isPhotoLibrary(path)
    }

    /// True for a folder on the way to iCloud Drive's Trash when it may be read: a step there only checks that each
    /// folder exists, it lists none of them.
    public func leadsToReadableTrash(_ url: URL) -> Bool {
        fullDiskAccess && iCloudTrashPath.hasPrefix(url.standardizedFileURL.path + "/")
    }

    public func isCloudStorage(_ url: URL) -> Bool {
        Self.isInside(url.standardizedFileURL.path, any: cloudPaths)
    }

    /// Opening a photo library asks for the Photo Library, wherever it is and whatever it is called.
    private static func isPhotoLibrary(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasSuffix(".photoslibrary") }
    }

    /// Opening a Music or TV library asks for Apple Music and the media library, which Full Disk Access may not cover.
    private static func isMediaLibrary(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasSuffix(".musiclibrary") || $0.hasSuffix(".tvlibrary") }
    }

    private static func isInside(_ path: String, any bases: [String]) -> Bool {
        bases.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}
