import CoreServices
import Foundation
import Platform

/// A login item as System Events lists it.
public struct LoginItem: Equatable, Sendable {
    public let name: String
    public let path: String

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

/// What reading the login items gave.
public enum LoginItemsRead: Equatable, Sendable {
    case items([LoginItem])
    /// macOS has not asked yet whether the app may control System Events.
    case notAsked
    /// The person said no in Privacy settings.
    case notAllowed
    case unreadable
}

/// Login items whose app no longer exists, read and removed through System Events.
enum LoginItems {
    static let systemEvents = "com.apple.systemevents"

    static func broken(_ items: [LoginItem]) -> [String] {
        items.map(\.path).filter(BrokenLaunchAgents.isGone)
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        switch env.loginItems() {
        case .notAsked: return .ready(note: "Checks when you run it")
        case .notAllowed: return .skip("Allow control of System Events first")
        case .unreadable: return .skip("Could not read login items")
        case .items(let items): return MaintenanceChecks.found(broken(items).count)
        }
    }

    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard case .items(let items) = env.loginItems() else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not read login items")
        }
        let paths = broken(items)
        guard !paths.isEmpty else { return MaintenanceResult(taskID: taskID, succeeded: true, message: "None found") }
        guard let removed = env.removeLoginItems(paths) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "System Events did not allow it")
        }
        return MaintenanceResult(
            taskID: taskID, succeeded: removed == paths.count, message: "Removed \(removed) of \(paths.count)")
    }

    // MARK: Live

    /// Asks macOS whether the app may control System Events, without showing the prompt.
    static func permission() -> OSStatus {
        var target = AEAddressDesc()
        let created = systemEvents.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, strlen($0), &target) }
        guard created == noErr else { return OSStatus(created) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
    }

    @Sendable static func readLive() -> LoginItemsRead {
        var status = permission()
        if status == OSStatus(procNotFound) {
            // The question needs System Events running; it starts hidden and quits itself when idle.
            _ = ProcessRunner.run("/usr/bin/open", ["-g", "-j", "-b", systemEvents])
            for _ in 0..<20 where status == OSStatus(procNotFound) {
                Thread.sleep(forTimeInterval: 0.1)
                status = permission()
            }
        }
        switch status {
        case noErr: break
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(errAEEventNotPermitted): return .notAllowed
        default: return .unreadable
        }
        return list() ?? .unreadable
    }

    static let listScript = """
        tell application "System Events"
            set out to ""
            repeat with li in login items
                set p to path of li
                if p is missing value then set p to ""
                set out to out & (name of li) & tab & p & linefeed
            end repeat
            return out
        end tell
        """

    /// Deletes the items whose path is one of the arguments, so no path is ever pasted into the script.
    static let removeScript = """
        on run argv
            set removed to 0
            tell application "System Events"
                repeat with i from (count of login items) to 1 by -1
                    try
                        set p to path of login item i
                        if argv contains p then
                            delete login item i
                            set removed to removed + 1
                        end if
                    end try
                end repeat
            end tell
            return removed
        end run
        """

    static func list() -> LoginItemsRead? {
        guard let result = ProcessRunner.run("/usr/bin/osascript", ["-e", listScript], timeout: 20), result.status == 0 else { return nil }
        return .items(parse(result.output))
    }

    static func parse(_ output: String) -> [LoginItem] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = fields.first else { return nil }
            return LoginItem(name: String(name), path: fields.count > 1 ? String(fields[1]) : "")
        }
    }

    @Sendable static func removeLive(_ paths: [String]) -> Int? {
        guard let result = ProcessRunner.run("/usr/bin/osascript", ["-e", removeScript] + paths, timeout: 30), result.status == 0
        else { return nil }
        return Int(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Whether Spotlight answers a search it must always be able to answer.
public enum SpotlightState: Equatable, Sendable {
    case answers
    case stuck
    case indexingOff
}

enum Spotlight {
    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        switch env.spotlight() {
        case .answers: .skip("Not needed now")
        case .indexingOff: .skip("Spotlight indexing is off")
        case .stuck: .found("Not answering")
        }
    }

    /// Calculator is part of macOS, so a working index finds it at once. No answer within five seconds is stuck.
    @Sendable static func probeLive() -> SpotlightState {
        if let status = ProcessRunner.run("/usr/bin/mdutil", ["-s", "/"], timeout: 5)?.output, status.contains("disabled") {
            return .indexingOff
        }
        let query = "kMDItemCFBundleIdentifier == 'com.apple.calculator'"
        guard let result = ProcessRunner.run("/usr/bin/mdfind", ["-onlyin", "/System/Applications", query], timeout: 5),
            result.status == 0, result.output.contains("Calculator.app")
        else { return .stuck }
        return .answers
    }
}
