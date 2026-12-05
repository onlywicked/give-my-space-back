import AppKit
public import Foundation

/// What is happening on the Mac right now. Injected so fixtures and tests can describe it.
public protocol SystemState: Sendable {
    func processWorkingDirectories() -> [URL]
    /// Files running programs run from: each process's executable and the paths in its arguments, like a script.
    func processPaths() -> [URL]
    func runningBundleIDs() -> Set<String>
    /// Lowercased bundle ids of the apps on this Mac. Empty means they could not be read.
    func installedBundleIDs() -> Set<String>
    func now() -> Date
}

public struct FixedSystemState: SystemState {
    public let workingDirectories: [URL]
    public let bundleIDs: Set<String>
    public let date: Date
    public let installed: Set<String>
    public let programs: [URL]

    public init(
        workingDirectories: [URL] = [],
        bundleIDs: Set<String> = [],
        installed: Set<String> = [],
        programs: [URL] = [],
        now: Date = Date()
    ) {
        self.workingDirectories = workingDirectories
        self.programs = programs
        self.bundleIDs = bundleIDs
        self.installed = Set(installed.map { $0.lowercased() })
        self.date = now
    }

    public func processWorkingDirectories() -> [URL] { workingDirectories }
    public func processPaths() -> [URL] { programs }
    public func runningBundleIDs() -> Set<String> { bundleIDs }
    public func installedBundleIDs() -> Set<String> { installed }
    public func now() -> Date { date }
}

/// A snapshot of the live system, taken once per scan or removal.
public struct LiveSystemState: SystemState {
    private let cwds: [URL]
    private let bundleIDs: Set<String>
    private let installed = InstalledOnce()
    private let programs = ProgramsOnce()

    public init() {
        cwds = Self.readWorkingDirectories()
        bundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    public func processWorkingDirectories() -> [URL] { cwds }
    public func processPaths() -> [URL] { programs.value }
    public func runningBundleIDs() -> Set<String> { bundleIDs }
    public func installedBundleIDs() -> Set<String> { installed.value }
    public func now() -> Date { Date() }

    /// One `lsof` call listing every process's current directory.
    private static func readWorkingDirectories() -> [URL] {
        guard let output = ProcessRunner.run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-Fn"])?.output else { return [] }
        return output.split(separator: "\n")
            .filter { $0.hasPrefix("n/") }
            .map { URL(fileURLWithPath: String($0.dropFirst())) }
    }
}

/// Reads the running programs' paths the first time a rule asks: one `ps` call for every process's command line.
/// Arguments split on spaces, so a path with a space is read only up to it; that still names its folder.
private final class ProgramsOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: [URL]?

    var value: [URL] {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let output = ProcessRunner.run("/bin/ps", ["-axww", "-o", "command="])?.output ?? ""
        let read = output.split(whereSeparator: \.isWhitespace)
            .filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: String($0)) }
        cached = read
        return read
    }
}

/// Reads the installed apps the first time they are asked for: the registry takes seconds, and most scans never need it.
private final class InstalledOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: Set<String>?

    var value: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let read = InstalledApps.bundleIDs()
        cached = read
        return read
    }
}
