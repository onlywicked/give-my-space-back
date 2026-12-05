import Foundation

/// A health check of the Mac and of the app's own files, and a Markdown copy for a bug report with no paths in it.
public enum Doctor {
    public struct Input: Sendable {
        public var totalBytes: Int64
        public var freeBytes: Int64
        /// Nil when the Trash cannot be read without Full Disk Access.
        public var trashBytes: Int64?
        public var fullDiskAccess: Bool
        public var uptimeDays: Int
        /// Nil when the log cannot be read; 0 when nothing was removed yet.
        public var logEntries: Int?
        public var rulesLoaded: Int
        public var rulesBroken: Int
        /// Nil when the list cannot be read.
        public var neverCleanItems: Int?
        /// Why the list of where apps leave files did not load; nil when it did.
        public var leftoversProblem: String?

        public init(
            totalBytes: Int64,
            freeBytes: Int64,
            trashBytes: Int64?,
            fullDiskAccess: Bool,
            uptimeDays: Int,
            logEntries: Int?,
            rulesLoaded: Int,
            rulesBroken: Int,
            neverCleanItems: Int?,
            leftoversProblem: String? = nil
        ) {
            self.totalBytes = totalBytes
            self.freeBytes = freeBytes
            self.trashBytes = trashBytes
            self.fullDiskAccess = fullDiskAccess
            self.uptimeDays = uptimeDays
            self.logEntries = logEntries
            self.rulesLoaded = rulesLoaded
            self.rulesBroken = rulesBroken
            self.neverCleanItems = neverCleanItems
            self.leftoversProblem = leftoversProblem
        }
    }

    public enum Action: Sendable { case openClean, showTrash, allowDiskAccess, openRules }

    public struct Issue: Equatable, Sendable {
        public let title: String
        public let detail: String
        public let action: Action?
        /// Needs attention soon, not just worth a look.
        public let severe: Bool
    }

    public struct Report: Equatable, Sendable {
        public let issues: [Issue]
        /// What works as expected, one line each.
        public let fine: [String]

        public func markdown(version: String) -> String {
            var lines = ["# GiveMySpaceBack Doctor", "", "Version \(version)", ""]
            lines += issues.map { "- [ ] \($0.title). \($0.detail)" }
            lines += fine.map { "- [x] \($0)" }
            return lines.joined(separator: "\n") + "\n"
        }
    }

    public static func report(_ input: Input, bytes: (Int64) -> String = Self.bytes) -> Report {
        var issues: [Issue] = []
        var fine: [String] = []
        // In Double and kept within 0 to 1, so no reading, however odd, can overflow.
        let used =
            input.totalBytes > 0 ? min(1, max(0, (Double(input.totalBytes) - Double(input.freeBytes)) / Double(input.totalBytes))) : 0
        if used >= 0.9 {
            issues.append(
                Issue(
                    title: "Disk is \(Int((used * 100).rounded()))% full", detail: "Only \(bytes(input.freeBytes)) free.",
                    action: .openClean, severe: true))
        }
        if let trash = input.trashBytes, trash > 5_000_000_000 {
            issues.append(
                Issue(title: "The Trash holds \(bytes(trash))", detail: "Emptying it frees the space.", action: .showTrash, severe: false))
        }
        if !input.fullDiskAccess {
            issues.append(
                Issue(title: "Disk Access is off", detail: "Scans skip your private folders.", action: .allowDiskAccess, severe: false))
        }
        if input.uptimeDays > 30 {
            issues.append(
                Issue(
                    title: "macOS has been running for \(input.uptimeDays) days",
                    detail: "A restart clears memory and finishes pending updates.",
                    action: nil, severe: false))
        }
        if input.rulesBroken > 0 {
            issues.append(
                Issue(
                    title: "\(input.rulesBroken) \(input.rulesBroken == 1 ? "rule" : "rules") could not be read",
                    detail: "Scans skip them until they are fixed.", action: .openRules, severe: false))
        } else {
            fine.append("\(input.rulesLoaded) rules loaded, none broken")
        }
        if let problem = input.leftoversProblem {
            issues.append(
                Issue(
                    title: "The list of where apps leave files could not be read",
                    detail: "Uninstall finds no leftovers until it is fixed: \(problem).", action: nil, severe: true))
        }
        if let entries = input.logEntries {
            fine.insert(entries == 0 ? "The operations log is empty" : "The operations log has \(entries) entries", at: 0)
        }
        if let items = input.neverCleanItems {
            fine.append(items == 0 ? "The Never Clean list is empty" : "The Never Clean list has \(items) \(items == 1 ? "item" : "items")")
        }
        return Report(issues: issues, fine: fine)
    }

    public static func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
}
