import CoreServices
public import Foundation
public import Platform
import Security

/// A file or folder an app keeps in ~/Library.
public struct Leftover: Identifiable, Equatable, Sendable {
    /// How the file was tied to the app.
    public enum Match: Equatable, Sendable {
        /// Named after the app's exact bundle id.
        case bundleID
        /// Named after the app only; another app with the same name could use it.
        case name
        /// A group container the developer's other apps can share.
        case groupContainer
        /// An installer receipt that lists the app among its files.
        case receipt
        /// Named after the exact bundle id of a helper inside the app.
        case embedded
        /// A plug-in signed by the same developer team as the app.
        case sameMaker
        /// A browser's folder of profiles: bookmarks, passwords, history, extensions.
        case browserProfile
        /// Listed by Homebrew for the app's cask, to remove with `brew uninstall --zap`.
        case homebrew
        /// A place the leftovers file names for this app.
        case knownPlace
        /// A browser's native messaging host whose program is inside the app.
        case browserBridge
    }

    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    /// Not chosen by default: found by the app's name (other apps may share it) or holding the app's own data.
    public let checkFirst: Bool
    public let match: Match
    /// Outside the home folder, for everyone on this Mac: removed as root after macOS asks for the password.
    public let needsPassword: Bool
    /// What it is, from the leftovers file, like "Settings for this Mac". Nil for items found another way.
    public let kind: String?

    public init(
        url: URL, bytes: Int64, checkFirst: Bool, match: Match = .bundleID, needsPassword: Bool = false, kind: String? = nil
    ) {
        self.url = url
        self.bytes = bytes
        self.checkFirst = checkFirst
        self.match = match
        self.needsPassword = needsPassword
        self.kind = kind
    }
}

public struct InstalledApp: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String
    public let appBytes: Int64
    public let lastUsed: Date?
    public let leftovers: [Leftover]
    public let isRunning: Bool
    /// Some places this app may keep files could not be checked without Full Disk Access.
    public let needsDiskAccess: Bool
    /// Another installed copy has the same bundle id, so its leftovers belong to both and are never removed.
    public let sharesBundleID: Bool
    /// How many places it may keep files could not be checked without Full Disk Access.
    public let lockedPlaces: Int
    /// When it was put on this Mac.
    public let installed: Date?
    /// What to know before uninstalling it, in plain sentences, like a crypto wallet in a browser's profiles.
    public let advisories: [String]
    /// The uninstaller the app ships, to use first for the parts only it knows about.
    public let ownUninstaller: URL?
    /// Security or device management software, removed only with its maker's own uninstaller.
    public let vendorOnly: Bool
    /// Homebrew installed it, as a cask.
    public var fromHomebrew = false
    /// On another disk than the startup disk.
    public var isExternal = false

    public init(
        url: URL,
        name: String,
        bundleID: String,
        version: String,
        appBytes: Int64,
        lastUsed: Date?,
        leftovers: [Leftover],
        isRunning: Bool,
        needsDiskAccess: Bool = false,
        sharesBundleID: Bool = false,
        lockedPlaces: Int = 0,
        installed: Date? = nil,
        advisories: [String] = [],
        ownUninstaller: URL? = nil,
        vendorOnly: Bool = false
    ) {
        self.url = url
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.appBytes = appBytes
        self.lastUsed = lastUsed
        self.leftovers = leftovers
        self.isRunning = isRunning
        self.needsDiskAccess = needsDiskAccess
        self.sharesBundleID = sharesBundleID
        self.lockedPlaces = lockedPlaces
        self.installed = installed
        self.advisories = advisories
        self.ownUninstaller = ownUninstaller
        self.vendorOnly = vendorOnly
    }

    public var leftoverBytes: Int64 { leftovers.reduce(0) { $0 + $1.bytes } }
    public var totalBytes: Int64 { appBytes + leftoverBytes }
}

public struct UninstallOutcome: Equatable, Sendable {
    public struct Failure: Equatable, Sendable {
        public let path: String
        public let reason: String
    }

    public var removed: [String] = []
    public var trashURLs: [String] = []
    public var failed: [Failure] = []
    /// Where the app bundle went, when it was moved. Nil when only its data was cleared or the app stayed.
    public var appTrashURL: String?
    /// Chosen leftovers that were no longer there when the uninstall ran.
    public var alreadyGone: [URL] = []
    /// Moved to the Trash, but something put a file at the same place right after: a helper still running, most often.
    public var reappeared: [String] = []

    public init(removed: [String] = [], trashURLs: [String] = [], failed: [Failure] = []) {
        self.removed = removed
        self.trashURLs = trashURLs
        self.failed = failed
    }
}

/// Apps in the Applications folders, their leftovers in ~/Library, and uninstalling them.
public struct AppInventory: Sendable {
    public let applicationFolders: [URL]
    /// The Applications folders on other disks, also in `applicationFolders`.
    public let externalFolders: [URL]
    public let home: URL
    /// Guarded places (other apps' containers) are never read without Full Disk Access, so macOS never prompts.
    public let access: DiskAccess
    public let trash: Trash
    public let lock: OperationLock
    /// Where system leftovers are looked for, `/` on a Mac. Nil looks only in the home folder, so a test never reads or
    /// asks to change this Mac's own system files.
    public let systemRoot: URL?
    /// Moves system leftovers, and apps only an administrator can move, behind one password prompt.
    public let adminShell: any AdminShell
    /// Installer receipts under `systemRoot`, read once and again when they change.
    let receipts: ReceiptIndex?
    /// Who signed each bundle, for matching plug-ins to the app.
    let teams: TeamCache
    /// The app groups each app declares, for matching group containers.
    let groups: GroupCache
    /// What Homebrew lists for each cask's app.
    let zaps: ZapIndex
    /// Where apps leave files, from `data/app-leftovers.yaml`.
    let locations: LeftoverLocations

    public init(
        applicationFolders: [URL],
        externalFolders: [URL] = [],
        home: URL,
        fullDiskAccess: Bool,
        trash: Trash = .system,
        lock: OperationLock? = nil,
        systemRoot: URL? = nil,
        adminShell: any AdminShell = AdminHelper(),
        teamID: @escaping @Sendable (URL) -> String? = Signing.teamID,
        groupsOf: @escaping @Sendable (URL) -> [String] = Signing.applicationGroups,
        homebrewInfo: @escaping @Sendable () -> String? = { nil },
        locations: LeftoverLocations = .builtIn
    ) {
        self.teams = TeamCache(read: teamID)
        self.groups = GroupCache(read: groupsOf)
        self.zaps = ZapIndex(read: homebrewInfo)
        self.locations = locations
        self.systemRoot = systemRoot
        self.adminShell = adminShell
        self.receipts = systemRoot.map { ReceiptIndex(folder: $0.appendingPathComponent("private/var/db/receipts", isDirectory: true)) }
        self.externalFolders = externalFolders.map(\.standardizedFileURL)
        self.applicationFolders = (applicationFolders + externalFolders).map(\.standardizedFileURL)
        self.home = home.standardizedFileURL
        self.access = DiskAccess(home: home, fullDiskAccess: fullDiskAccess)
        self.trash = trash
        self.lock = lock ?? OperationLock(home: home)
    }

    /// Probes this Mac for Full Disk Access; looks for leftovers only in the home folder.
    public init(applicationFolders: [URL], home: URL) {
        self.init(applicationFolders: applicationFolders, home: home, fullDiskAccess: DiskAccess.probeFullDiskAccess())
    }

    /// This Mac: its Applications folders, its system Library, and whether the app has Full Disk Access.
    public static func standard() -> Self {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Self(
            applicationFolders: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")],
            externalFolders: externalApplicationFolders(), home: home,
            fullDiskAccess: DiskAccess.probeFullDiskAccess(), systemRoot: URL(fileURLWithPath: "/"), homebrewInfo: ZapIndex.live)
    }

    /// How many apps a scan will look at, for a progress bar.
    public var appCount: Int { applicationFolders.flatMap(Self.appBundles).count }

    /// `found` hears about each app as soon as it is described, so a list can fill in while the rest are sized.
    /// Every installed app with its leftovers. With `stop` given and stopped, the apps not yet looked at are left out.
    public func scan(
        state: any SystemState, stop: StopSignal? = nil, found: @Sendable (InstalledApp) -> Void = { _ in }
    ) -> [InstalledApp] {
        let running = state.runningBundleIDs()
        let bundles = applicationFolders.flatMap(Self.appBundles)
        // Homebrew is asked once, before the parallel part, so no reader waits on another.
        _ = zaps.paths(forApp: "")
        let apps = LockedArray([InstalledApp?](repeating: nil, count: bundles.count))
        DispatchQueue.concurrentPerform(iterations: bundles.count) { index in
            guard stop?.isStopped != true else { return }
            let app = describe(bundles[index], running: running)
            apps.set(index, app)
            if let app { found(app) }
        }
        let found = apps.values.compactMap { $0 }
        let counts = Dictionary(grouping: found, by: \.bundleID).mapValues(\.count)
        return
            found
            .map { app in counts[app.bundleID, default: 0] > 1 ? app.sharingBundleID() : app }
            .sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
    }

    /// Other installed copies of an app with this bundle id.
    func otherCopies(of bundleID: String, except bundle: URL) -> [URL] {
        applicationFolders.flatMap { folder -> [URL] in
            Self.appBundles(in: folder).filter { $0.standardizedFileURL != bundle }
        }
        .filter {
            (NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String) == bundleID
        }
    }

    /// Real app bundles in a folder, and in the folders directly inside it, like `Adobe Photoshop 2026/`. Symlinks are
    /// skipped: Safari, for one, is a link into the sealed system volume.
    static func appBundles(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey]
        let items =
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        func isReal(_ item: URL) -> Bool { (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true }
        let apps = items.filter { $0.pathExtension == "app" && isReal($0) }
        let folders = items.filter {
            $0.pathExtension != "app" && isReal($0) && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        let nested = folders.flatMap { inner in
            ((try? FileManager.default.contentsOfDirectory(at: inner, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? [])
                .filter { $0.pathExtension == "app" && isReal($0) }
        }
        return apps + nested
    }

    /// Whether an app sits where the list finds apps: in an Applications folder, or one folder inside it.
    func isListedLocation(_ bundle: URL) -> Bool {
        let parent = bundle.deletingLastPathComponent().standardizedFileURL
        return applicationFolders.contains(parent) || applicationFolders.contains(parent.deletingLastPathComponent().standardizedFileURL)
    }

    func describe(_ bundle: URL, running: Set<String>) -> InstalledApp? {
        guard let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
            let bundleID = info["CFBundleIdentifier"] as? String
        else { return nil }
        let name =
            (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            ?? bundle.deletingPathExtension().lastPathComponent
        var leftovers = leftovers(bundleID: bundleID, name: name)
        if !bundleID.lowercased().hasPrefix("com.apple.") {
            leftovers += helperLeftovers(in: bundle, appID: bundleID, besides: leftovers)
            leftovers += receiptLeftovers(app: bundle)
            leftovers += plugInLeftovers(app: bundle)
            // The profiles folder can also match by the app's name (Firefox); it is listed once, as profiles.
            let profiles = browserProfileLeftovers(bundleID: bundleID)
            leftovers.removeAll { item in profiles.contains { $0.url.path.lowercased() == item.url.path.lowercased() } }
            leftovers += profiles
        }
        leftovers = withDeclaredGroups(leftovers, app: bundle)
        if !bundleID.lowercased().hasPrefix("com.apple.") {
            leftovers += zapLeftovers(app: bundle, besides: leftovers)
            leftovers += appSpecificLeftovers(bundleID: bundleID, besides: leftovers, others: otherApps(than: bundle))
            leftovers += browserBridges(app: bundle)
        }
        let locked = lockedPlaces(bundleID: bundleID)
        var described = InstalledApp(
            url: bundle,
            name: bundle.deletingPathExtension().lastPathComponent,
            bundleID: bundleID,
            version: (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? "",
            appBytes: Sizer.allocatedBytes(of: bundle),
            lastUsed: Self.lastUsed(bundle, executable: info["CFBundleExecutable"] as? String),
            leftovers: leftovers,
            isRunning: running.contains(bundleID),
            needsDiskAccess: locked > 0,
            lockedPlaces: locked,
            installed: (try? bundle.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
            advisories: bundleID.lowercased().hasPrefix("com.apple.") ? [] : advisories(bundle: bundle, bundleID: bundleID, info: info),
            ownUninstaller: Self.ownUninstaller(of: bundle),
            vendorOnly: locations.needsVendorUninstaller(bundleID: bundleID, name: bundle.deletingPathExtension().lastPathComponent)
        )
        described.fromHomebrew = zaps.installs(app: bundle.lastPathComponent)
        described.isExternal = externalFolders.contains { bundle.standardizedFileURL.path.hasPrefix($0.path + "/") }
        return described
    }

    /// A reverse-DNS bundle id like `com.example.app`: never empty, never a path.
    static func isValidBundleID(_ id: String) -> Bool {
        id.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_-]*(\.[A-Za-z0-9_][A-Za-z0-9_-]*)+/) != nil
    }

    /// An app name usable as one folder name: long enough to be specific, never a path.
    static func isUsableName(_ name: String) -> Bool {
        name.count >= 4 && !name.contains("/") && !name.hasPrefix(".") && !name.contains(":")
    }

    /// Files an app keeps in ~/Library, at the places `data/app-leftovers.yaml` names: by exact bundle id and, as
    /// check-first, by app name. Every match sits in its expected Library folder.
    public func leftovers(bundleID: String, name: String) -> [Leftover] {
        guard Self.isValidBundleID(bundleID) else { return [] }
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let safety = PathSafety(home: home)
        var seen = Set<String>()
        let found = locations.home.flatMap { place -> [Leftover] in
            if place.byName && !Self.isUsableName(name) { return [] }
            // Checked before touching the folder: even looking into another app's container makes macOS ask.
            let folder = library.appendingPathComponent(place.folder, isDirectory: true)
            guard !access.needsPermission(folder) || place.item != nil else { return [] }
            return place.items(in: library, id: bundleID, name: name).compactMap { url in
                guard !access.needsPermission(url), safety.check(url) == .ok, seen.insert(url.path.lowercased()).inserted else {
                    return nil
                }
                let match: Leftover.Match = place.shared ? .groupContainer : place.byName ? .name : .bundleID
                return Leftover(
                    url: url, bytes: Sizer.allocatedBytes(of: url, skipping: access),
                    checkFirst: place.review || place.shared || place.byName, match: match, kind: place.kind)
            }
        }
        return found + systemLeftovers(bundleID: bundleID, name: name)
    }

    /// Who made the app, from its signature: the company in a Developer ID certificate, or Apple for its own apps.
    /// Apps from the App Store and unsigned apps give no name.
    public static func maker(of bundle: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
            let leaf = certificates.first, let summary = SecCertificateCopySubjectSummary(leaf) as String?
        else { return nil }
        if summary == "Software Signing" { return "Apple" }
        let prefix = "Developer ID Application: "
        guard summary.hasPrefix(prefix) else { return nil }
        var name = String(summary.dropFirst(prefix.count))
        // "Google LLC (EQHXZ8M8AV)": the team id in brackets is not part of the name.
        if let open = name.range(of: " (", options: .backwards), name.hasSuffix(")") { name = String(name[..<open.lowerBound]) }
        return name
    }

    /// Places the app may keep files that macOS guards: its container and its group containers. Without Full Disk
    /// Access they are not opened, so they cannot be checked.
    func lockedPlaces(bundleID: String) -> Int {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return [library.appendingPathComponent("Containers/\(bundleID)"), library.appendingPathComponent("Group Containers")]
            .filter(access.needsPermission).count
    }

    /// When the app last ran: the access time of its executable, which macOS updates on launch.
    /// Spotlight's last-used date is only a fallback; recent macOS versions often leave it empty.
    static func lastUsed(_ bundle: URL, executable: String?) -> Date? {
        if let executable {
            let binary = bundle.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
            if let accessed = try? binary.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate { return accessed }
        }
        guard let item = MDItemCreateWithURL(nil, bundle as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
