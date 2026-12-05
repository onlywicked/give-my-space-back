public import DiskUsage
public import FolderNotes
public import Foundation
public import Observation
public import Platform

/// Disk Map: the sizes of one folder's items, with navigation into folders.
@MainActor @Observable
public final class DiskMapModel {
    public internal(set) var path: [URL]
    public internal(set) var items: [DiskItem] = []
    /// The order items arrived in while sizes come in, so each keeps its color until the list settles.
    public internal(set) var arrival: [String: Int] = [:]
    public private(set) var isLoading = false
    /// Names of items still being measured.
    public private(set) var pending: [String] = []
    /// Items shown as "at least" because they took longer than `sizingBudget`, being sized again without a limit.
    public var stillSizing: [DiskItem] { items.filter(\.stillSizing) }
    /// Seconds each item is sized for before the list shows "at least" and finishes it in the background.
    private let sizingBudget: TimeInterval
    public let home: URL
    private var loadID = 0
    /// Finished measurements by folder, so navigating back is instant. Cleared by `refresh()`.
    private var measured: [URL: [DiskItem]] = [:]

    public private(set) var access: DiskAccess
    /// False until the person asks to measure; nothing is read before that. True at launch when a measurement was saved.
    public internal(set) var hasMeasured = false
    /// When the items on screen were measured, if they come from an earlier measurement rather than this one.
    public private(set) var savedAt: Date?
    /// How the folder changed since its last saved measurement, once it was measured again.
    public private(set) var growth: Growth?
    private var growths: [URL: Growth] = [:]
    /// Last measurements, kept between launches. Nil keeps nothing.
    let savedScans: SavedScans?
    /// Saved measurements older than the last Refresh are not shown, so a folder never looks older than the one above it.
    private var freshSince: Date?

    private let trash: Trash
    /// The startup disk's root. At this level the map shows the curated whole-disk entries.
    public let volume: URL
    /// Plain words for known folders, from the open notes database.
    public let notes: FolderNotes
    /// Whose thousands of known folders are, from `notes/catalog/`.
    public let catalog: FolderCatalog?

    public init(
        root: URL,
        home: URL,
        fullDiskAccess: Bool,
        trash: Trash = .system,
        savedScans: SavedScans? = nil,
        volume: URL = URL(fileURLWithPath: "/"),
        usedInLastYear: @escaping @Sendable (URL) -> Bool = RecentUse.live,
        sizingBudget: TimeInterval = 20,
        owners: @escaping @Sendable ([(name: String, onlyApps: Bool)]) -> [String: FolderOwner] = LiveOwners.lookup,
        catalog: FolderCatalog? = nil
    ) {
        self.ownerLookup = owners
        self.catalog = catalog ?? FolderCatalog.builtIn(home: home)
        self.usedInLastYear = usedInLastYear
        self.sizingBudget = sizingBudget
        self.trash = trash
        self.savedScans = savedScans
        self.volume = volume.standardizedFileURL
        self.notes = FolderNotes(notes: NotesLoader.locateBuiltIn().map { NotesLoader.load(folder: $0).notes } ?? [], home: home)
        self.path = [root.standardizedFileURL]
        self.home = home.standardizedFileURL
        self.access = DiskAccess(home: home, fullDiskAccess: fullDiskAccess)
        // Each launch starts on the start screen; it says when the last measurement was, and can show it.
        measuredAt = savedScans?.scan(of: root.standardizedFileURL)?.date
    }

    /// Probes this Mac for Full Disk Access.
    public convenience init(root: URL, home: URL, savedScans: SavedScans? = nil) {
        self.init(root: root, home: home, fullDiskAccess: DiskAccess.probeFullDiskAccess(), savedScans: savedScans)
    }

    /// Call when the person may have changed Disk Access (the app became active again). Remeasures if it changed.
    public func recheckAccess() async {
        let now = DiskAccess.probeFullDiskAccess()
        guard now != access.fullDiskAccess else { return }
        access = DiskAccess(home: home, fullDiskAccess: now)
        await refresh()
    }

    public var current: URL { path.last ?? home }
    public var isAtTopOfDisk: Bool { current == volume }
    public func note(for item: DiskItem) -> FolderNote? { notes.match(path: item.url.path) }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    /// The folder's files by kind and by last change, added up from its items.
    public var insights: SpaceProfile { items.compactMap(\.profile).reduce(SpaceProfile(), +) }

    /// Items nothing in which was changed, opened or added for a year, largest first.
    public var unchangedForAYear: [DiskItem] {
        unchangedByDate.filter { !usedRecently.contains($0.id) }
    }

    /// Items in which nothing changed for a year, before Spotlight is asked whether they were opened or added.
    private var unchangedByDate: [DiskItem] {
        let yearAgo = Date().addingTimeInterval(-365 * 86_400)
        return items.filter { $0.profile?.newestChange.map { $0 < yearAgo } ?? false }.sorted { $0.bytes > $1.bytes }
    }

    /// Items Spotlight says something in was opened or added in the last year.
    private var usedRecently: Set<String> = []
    private let usedInLastYear: @Sendable (URL) -> Bool
    /// The app each folder named for one belongs to, by folder name.
    public private(set) var owners: [String: FolderOwner] = [:]
    private let ownerLookup: @Sendable ([(name: String, onlyApps: Bool)]) -> [String: FolderOwner]

    /// The owner of an item whose note names its app from the folder's name.
    public func owner(of item: DiskItem) -> FolderOwner? {
        guard let note = note(for: item), note.ownerFromName, let segment = notes.wildcardSegment(of: note, in: item.url.path)
        else { return nil }
        return owners[segment]
    }

    /// Looks up the owners of the items whose notes name one, off the main thread.
    private func findOwners() async {
        let segments = items.compactMap { item -> (name: String, onlyApps: Bool)? in
            guard let note = note(for: item), note.ownerFromName, let name = notes.wildcardSegment(of: note, in: item.url.path)
            else { return nil }
            return (name, note.onlyApps)
        }
        let missing = segments.filter { owners[$0.name] == nil }
        guard !missing.isEmpty else { return }
        let lookup = ownerLookup
        let found = await Task.detached { lookup(missing) }.value
        owners.merge(found) { _, new in new }
    }

    /// Asks Spotlight about each item that looks unused by its dates, off the main thread.
    private func checkRecentUse() async {
        let candidates = unchangedByDate.map(\.url)
        let check = usedInLastYear
        let id = loadID
        let found = await Task.detached {
            Set(candidates.filter(check).map(\.path))
        }.value
        // An answer about a folder the person has left, or measured again since, says nothing about what is shown now.
        guard id == loadID else { return }
        usedRecently = found
    }

    public enum Sort: String, CaseIterable, Identifiable, Sendable {
        case largest = "Largest"
        case name = "Name"
        public var id: Self { self }
    }

    public var sort: Sort = .largest

    /// The folder as a map, its largest files, or its insights.
    public enum Section: Sendable { case map, files, insights }
    public var section = Section.map

    /// Items ticked in Select mode, by id.
    public var selection: Set<String> = []
    /// Select mode: each item has a checkbox and the chosen ones move to the Trash together.
    public var isSelecting = false {
        didSet { if !isSelecting { selection = [] } }
    }
    /// The largest files anywhere in `largestFilesFolder`, largest first.
    public internal(set) var largestFiles: [DiskItem] = []
    public internal(set) var largestFilesFolder: URL?
    public internal(set) var isFindingFiles = false
    /// Counts searches for the largest files, so only the latest one changes what the screen shows.
    var largestFilesSearch = 0
    /// Whether the search stopped at its time limit before it looked everywhere.
    public internal(set) var largestFilesPartial = false
    /// The items in the chosen order; `items` stays largest first for the map.
    public var sortedItems: [DiskItem] {
        switch sort {
        case .largest: items
        case .name: items.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        }
    }

    /// Stops all sizing in the current folder, the full sizes of slow items and the search for its largest files. What
    /// was measured stays on screen; the folder is measured again next time.
    public func stop() {
        sizingStopped = isLoading || !stillSizing.isEmpty
        loadID += 1
        pending = []
        isLoading = false
        isFinishing = false
        stopSignal.stop()
        stopSignal = StopSignal()
        isFindingFiles = false
        largestFilesFolder = nil
    }

    /// The disk's hidden and purgeable share, which is only right once every size is in.
    public var showsDiskTotals: Bool { isAtTopOfDisk && !isWorking && !sizingStopped && stillSizing.isEmpty }

    /// Sizing or searching that Stop would end.
    public var isWorking: Bool { isLoading || isFinishing || isFindingFiles }
    /// Full sizes still coming in for items that ran out of time on the first pass.
    public private(set) var isFinishing = false
    /// Stop ended sizing before every item had its full size.
    public private(set) var sizingStopped = false
    /// The apps behind local snapshots other than macOS's own, found at the top of the disk.
    public internal(set) var otherSnapshots: [String] = []
    /// `tmutil listlocalsnapshots /`. The app sets `OtherSnapshots.listLive`; without it none are read.
    public var snapshotList: @Sendable () -> String? = { nil }
    /// Measures other accounts' folders with an administrator password.
    public var adminShell: any AdminShell = AdminHelper()
    /// When the folder Disk Map starts at was last measured, saved or this session.
    public internal(set) var measuredAt: Date?
    /// Folder sizes measured inside the items sized this session, so opening one needs no walk.
    let directoryIndex = DirectoryIndex()
    /// Ended by Stop or by the next measurement; each measurement gets its own.
    var stopSignal = StopSignal()

    /// Lists the folder at once, then fills in sizes as each item is measured, largest first.
    public func load() async {
        hasMeasured = true
        loadID += 1
        let myID = loadID
        isLoading = true
        sizingStopped = false
        // The measurement this one replaces stops now; this one has a signal of its own, so that one ending never stops it.
        stopSignal.stop()
        stopSignal = StopSignal()
        let stop = stopSignal
        // Ticks belong to the folder they were made in.
        selection = []
        isSelecting = false
        items = []
        arrival = [:]
        let folder = current
        if let cached = measured[folder] {
            show(cached, savedAt: nil, growth: growths[folder])
            return
        }
        // A saved measurement stands for the folder only while it is fresh: under two weeks old, with the
        // folder's own date unchanged. Otherwise it is measured again, and what grew is worked out against the saved one.
        if let savedScans, let saved = savedScans.scan(of: folder), freshSince.map({ saved.date >= $0 }) ?? true,
            savedScans.freshness(of: saved, folder: folder) == .fresh
        {
            show(saved.items, savedAt: saved.date, growth: nil)
            return
        }
        savedAt = nil
        growth = nil
        let (access, volume, home) = (access, volume, home)
        let listed = await Task.detached { () -> [(url: URL, name: String)] in
            folder == volume
                ? FolderSizes.wholeDiskEntries(volume: volume, home: home)
                : FolderSizes.entries(of: folder, access: access).map { ($0, $0.lastPathComponent) }
        }.value
        guard myID == loadID else { return }
        let labels = Dictionary(listed.map { ($0.url, $0.name) }, uniquingKeysWith: { a, _ in a })
        // Folders measured with the one above them come from the index; only the rest are walked.
        let (known, entries) = fromIndex(listed.map(\.url), labels: labels)
        for item in known { insert(item) }
        pending = entries.map(\.lastPathComponent).sorted()
        for await item in FolderSizes.sizes(
            of: entries, access: access, labels: labels, budget: sizingBudget, stop: stop, index: directoryIndex)
        {
            guard myID == loadID else { return }
            pending.removeAll { $0 == item.name }
            insert(item)
        }
        guard myID == loadID else { return }
        isLoading = false
        await finishSizing(folder: folder, id: myID, labels: labels, stop: stop)
        guard myID == loadID else { return }
        measured[folder] = items
        if folder == path.first { measuredAt = Date() }
        await remember(items, of: folder)
        await findOtherSnapshots()
        await checkRecentUse()
        await findOwners()
    }

    /// Sizes again, with no time limit, each item that ran out of time, replacing its "at least" as each finishes.
    private func finishSizing(folder: URL, id: Int, labels: [URL: String], stop: StopSignal) async {
        let slow = stillSizing.map(\.url)
        guard !slow.isEmpty else { return }
        isFinishing = true
        defer { if id == loadID { isFinishing = false } }
        for await item in FolderSizes.sizes(of: slow, access: access, labels: labels, stop: stop, index: directoryIndex) {
            guard id == loadID else { return }
            items.removeAll { $0.id == item.id }
            let index = items.firstIndex { $0.bytes < item.bytes } ?? items.endIndex
            items.insert(item, at: index)
        }
    }

    func show(_ shown: [DiskItem], savedAt: Date?, growth: Growth?) {
        items = shown
        self.savedAt = savedAt
        self.growth = growth
        pending = []
        isLoading = false
        Task {
            await checkRecentUse()
            await findOwners()
        }
    }

    /// Compares a finished measurement with the saved one, then saves it in its place.
    private func remember(_ items: [DiskItem], of folder: URL) async {
        guard let savedScans else { return }
        let found = await Task.detached { () -> Growth? in
            let previous = savedScans.scan(of: folder)
            savedScans.save(items, of: folder)
            return previous.map { Growth(since: $0, now: items) }
        }.value
        growths[folder] = found
        if current == folder { growth = found }
    }

    /// Measures the current folder again, and forgets every other folder's sizes.
    public func refresh() async {
        measured = [:]
        directoryIndex.removeAll()
        growths = [:]
        freshSince = Date()
        await load()
    }

    public func open(_ item: DiskItem) async {
        guard item.isFolder, !item.needsAccess, !item.protectedByMacOS else { return }
        path.append(item.url)
        await load()
    }

    public func goTo(index: Int) async {
        guard path.indices.contains(index) else { return }
        path = Array(path.prefix(index + 1))
        await load()
    }

    /// Moves an item to the Trash or deletes it. Returns why it was refused, or nil on success.
    public func remove(_ item: DiskItem, mode: RemovalMode) async -> String? {
        if case .refused(let why) = PathSafety(home: home).check(item.url) { return "Can't remove: \(why)" }
        let (trash, url) = (trash, item.url)
        let result = OperationLock(home: home).run("Disk Map") { () -> String? in
            do {
                switch mode {
                case .trash: _ = try trash.move(url)
                case .delete: try FileManager.default.removeItem(at: url)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        switch result {
        case .busy(let holder): return "Can't remove now: another cleanup is running (\(holder))"
        case .done(let failure?): return failure
        case .done(nil): break
        }
        OperationsLog(home: home).append([
            .init(area: "Disk Map", action: mode == .trash ? "trashed" : "deleted", bytes: item.bytes, path: item.url.path)
        ])
        items.removeAll { $0.id == item.id }
        directoryIndex.remove(item.url.path)
        largestFiles.removeAll { $0.id == item.id || $0.url.path.hasPrefix(item.url.path + "/") }
        // Every folder above this one is now smaller.
        measured = measured.filter { !item.url.path.hasPrefix($0.key.path + "/") }
        measured[current] = items
        savedScans?.forget(above: item.url)
        savedScans?.save(items, of: current, at: savedAt ?? Date())
        return nil
    }
}
