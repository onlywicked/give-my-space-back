import Foundation
import Platform

/// Time Machine's local snapshots of the startup disk: the space macOS shows as purgeable.
public enum LocalSnapshots {
    static let tmutil = "/usr/bin/tmutil"

    /// The dates of Time Machine's own snapshots, like `2026-11-28-101530`. Every other snapshot `tmutil` lists, such as
    /// macOS update snapshots, is left out, so it can never be deleted.
    static func timeMachineDates(in list: String) -> [String] {
        list.split(whereSeparator: \.isNewline).compactMap { line in
            let name = line.trimmingCharacters(in: .whitespaces)
            let prefix = "com.apple.TimeMachine."
            let suffix = ".local"
            guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
            let date = String(name.dropFirst(prefix.count).dropLast(suffix.count))
            let isDate = date.count == 17 && date.allSatisfy { $0.isNumber || $0 == "-" }
            return isDate ? date : nil
        }
    }

    static func listLive() -> String? {
        guard let result = ProcessRunner.run(tmutil, ["listlocalsnapshots", "/"], timeout: 20), result.status == 0 else { return nil }
        return result.output
    }
}
