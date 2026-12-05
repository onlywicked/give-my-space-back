import CryptoKit
public import Foundation
public import Platform
public import RuleFormat

/// One thing a rule found, with its size and, when kept, why.
public struct Finding: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let ruleID: String
    public let source: String
    public let path: String
    public let bytes: Int64
    public let safety: Safety
    public let keptReason: KeepReason?
    /// The item the scan saw. Removal skips the path when it now points at something else.
    public let identity: FileIdentity?

    public init(
        ruleID: String, source: String, path: String, bytes: Int64, safety: Safety, keptReason: KeepReason?, identity: FileIdentity? = nil
    ) {
        self.id = Self.makeID(ruleID: ruleID, path: path, identity: identity)
        self.ruleID = ruleID
        self.source = source
        self.path = path
        self.bytes = bytes
        self.safety = safety
        self.keptReason = keptReason
        self.identity = identity
    }

    /// First 12 hex characters of SHA-256 of the rule, the path and the item's identity, so an id from an earlier scan
    /// never names a different item that later appeared at the same path.
    public static func makeID(ruleID: String, path: String, identity: FileIdentity? = nil) -> String {
        let item = identity.map { "\n\($0.device):\($0.inode)" } ?? ""
        let digest = SHA256.hash(data: Data((ruleID + "\n" + path + item).utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(12).description
    }
}

public enum ScanCache {
    public static var defaultURL: URL { url(home: FileManager.default.homeDirectoryForCurrentUser) }
    public static func url(home: URL) -> URL { home.appendingPathComponent("Library/Caches/GiveMySpaceBack/last-scan.json") }

    /// What a scan saw: its findings and the project folders it searched, so removal re-matches against the same folders.
    public struct Record: Codable, Equatable, Sendable {
        public var projectRoots: [String]?
        public var findings: [Finding]
    }

    public static func save(_ findings: [Finding], roots: [URL]? = nil, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let record = Record(projectRoots: roots?.map(\.path), findings: findings)
        try encoder.encode(record).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> [Finding] {
        try loadRecord(from: url).findings
    }

    public static func loadRecord(from url: URL) throws -> Record {
        let data = try Data(contentsOf: url)
        if let record = try? JSONDecoder().decode(Record.self, from: data) { return record }
        return Record(projectRoots: nil, findings: try JSONDecoder().decode([Finding].self, from: data))
    }
}

/// Settings shared by the CLI and the app.
public struct Settings: Codable, Equatable, Sendable {
    /// How Safe items are removed. Review items always go to the Trash.
    public var removalMode: RemovalMode = .delete
    /// Project folders to search, like `~/code`. Nil means the defaults.
    public var projectRoots: [String]?
    /// Rules the person turned on or off in Rules; anything else follows the rule's own `enabled`.
    public var rulesOn: [String]?
    public var rulesOff: [String]?
    /// The age the person chose for a rule that finds things by age, like "30d" for old chats.
    public var ruleAges: [String: String]?

    public init(removalMode: RemovalMode = .delete, projectRoots: [String]? = nil, rulesOn: [String]? = nil, rulesOff: [String]? = nil) {
        self.removalMode = removalMode
        self.projectRoots = projectRoots
        self.rulesOn = rulesOn
        self.rulesOff = rulesOff
    }

    public func isEnabled(_ rule: Rule) -> Bool {
        if rulesOff?.contains(rule.id) == true { return false }
        if rulesOn?.contains(rule.id) == true { return true }
        return rule.enabledByDefault
    }

    public static var defaultURL: URL { url(home: FileManager.default.homeDirectoryForCurrentUser) }
    public static func url(home: URL) -> URL { home.appendingPathComponent("Library/Application Support/GiveMySpaceBack/settings.json") }

    /// A missing or unreadable file gives the defaults.
    public static func load(from url: URL) -> Self {
        guard let data = try? Data(contentsOf: url), let settings = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self()
        }
        return settings
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// Reads the saved settings, applies `change` and saves, holding a lock so two writers never undo each other. Each
    /// caller changes only the fields it owns: Settings its removal mode and folders, Rules its switches.
    public static func update(at url: URL, _ change: (inout Self) -> Void) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let result = try OperationLock(url: url.appendingPathExtension("lock")).run("settings") { () throws in
            var settings = load(from: url)
            change(&settings)
            try settings.save(to: url)
        }
        if case .busy(let holder) = result { throw SettingsBusy(holder: holder) }
    }
}

public struct SettingsBusy: Error, CustomStringConvertible {
    public let holder: String
    public var description: String { "Settings are being changed by \(holder); try again" }
}

extension Finding {
    /// Findings with nothing counted twice. A finding of a `general` rule, like the one for any folder tagged as a
    /// cache, is dropped when a specific rule found the same folder, one inside it, or one around it: the specific rule
    /// knows the folder better.
    public static func withoutOverlaps(_ findings: [Finding], general: Set<String>) -> [Finding] {
        let specificPaths = findings.filter { !general.contains($0.ruleID) }.map(\.path)
        func overlaps(_ path: String) -> Bool {
            specificPaths.contains { $0 == path || $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }
        }
        var seen = Set<String>()
        let kept = findings.filter { finding in
            if general.contains(finding.ruleID), overlaps(finding.path) { return false }
            return seen.insert(finding.path).inserted
        }
        // An item inside another item that will be removed goes with it, so it is never counted twice.
        let paths = Set(kept.filter { $0.keptReason == nil }.map(\.path))
        return kept.filter { finding in
            var parent = (finding.path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if paths.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    /// The same, with the general rules read from the rules: those that find any folder tagged as a cache.
    public static func withoutOverlaps(_ findings: [Finding], rules: [LoadedRule]) -> [Finding] {
        let general = Set(rules.filter { if case .tagged = $0.rule.find { true } else { false } }.map(\.rule.id))
        return withoutOverlaps(findings, general: general)
    }
}
