public import CleanEngine
public import Foundation
public import Observation
public import RuleFormat
import RuleTesting

public struct RuleRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let category: RuleCategory
    public let safety: Safety
    public let source: String
    public let matchCount: Int
    public let matchBytes: Int64
    public let keptCount: Int
    /// Scans run it. Off for rules that start off, like old chats, until the person turns them on.
    public let isOn: Bool
    /// The first place it looks, for the line under its name.
    public let looksIn: String
}

public struct RuleDetail: Equatable, Sendable {
    public let row: RuleRow
    public let description: String
    public let version: Int
    public let yaml: String
    /// The rule file on this Mac: inside the app for built-in rules, in your rules folder for yours.
    public let file: URL
    public let fixturesPassed: Int
    public let fixturesTotal: Int
    public let fixtureError: String?
    /// Every place it looks.
    public let places: [String]
    /// When it leaves an item alone.
    public let neverRemoves: [String]
}

/// The Rules tab: every loaded rule, what it matched in the last scan, and its file and fixtures.
@MainActor @Observable
public final class RulesModel {
    public enum Sort: String, CaseIterable, Identifiable, Sendable {
        case category = "Category"
        case found = "Found on this Mac"
        case name = "Name"
        public var id: Self { self }
    }

    public struct Section: Equatable, Sendable {
        /// Empty when the list is not split into sections.
        public let title: String
        public let rows: [RuleRow]
    }

    public var config: EngineConfig
    public private(set) var rules: [RuleRow] = []
    public private(set) var errors: [RuleError] = []
    public var sort: Sort = .category
    public var search = ""
    /// A rule another screen asked to show; the list selects it and clears this.
    public var focus: String?
    private var loaded: [String: LoadedRule] = [:]
    @ObservationIgnored private var detailCache: [String: RuleDetail] = [:]
    @ObservationIgnored private var findings: [Finding] = []

    public init(config: EngineConfig) {
        self.config = config
    }

    public func reload(findings: [Finding]) {
        self.findings = findings
        let result = config.loadRules()
        errors = result.errors
        loaded = Dictionary(result.rules.map { ($0.rule.id, $0) }, uniquingKeysWith: { a, _ in a })
        detailCache = [:]
        let byRule = Dictionary(grouping: findings, by: \.ruleID)
        let settings = config.settings()
        rules = result.rules.map { item in
            let matches = byRule[item.rule.id] ?? []
            return RuleRow(
                id: item.rule.id, name: item.rule.name, category: item.rule.category, safety: item.rule.safety,
                source: item.source.label, matchCount: matches.count,
                matchBytes: matches.filter { $0.keptReason == nil }.reduce(0) { $0 + $1.bytes },
                keptCount: matches.filter { $0.keptReason != nil }.count,
                isOn: settings.isEnabled(item.rule), looksIn: item.rule.find.places.first ?? ""
            )
        }
        .sorted { ($0.matchBytes, $1.name) > ($1.matchBytes, $0.name) }
    }

    /// Turns a rule on or off for scans and saves it in settings.
    public func setRule(_ id: String, on: Bool) {
        let offByDefault = loaded[id]?.rule.enabledByDefault == false
        try? Settings.update(at: config.settingsURL) { settings in
            var turnedOn = Set(settings.rulesOn ?? [])
            var turnedOff = Set(settings.rulesOff ?? [])
            if on {
                turnedOff.remove(id)
                if offByDefault { turnedOn.insert(id) }
            } else {
                turnedOn.remove(id)
                turnedOff.insert(id)
            }
            settings.rulesOn = turnedOn.isEmpty ? nil : turnedOn.sorted()
            settings.rulesOff = turnedOff.isEmpty ? nil : turnedOff.sorted()
        }
        if let index = rules.firstIndex(where: { $0.id == id }) {
            let row = rules[index]
            rules[index] = RuleRow(
                id: row.id, name: row.name, category: row.category, safety: row.safety, source: row.source, matchCount: row.matchCount,
                matchBytes: row.matchBytes, keptCount: row.keptCount, isOn: on, looksIn: row.looksIn)
        }
        detailCache[id] = nil
    }

    /// Copies a built-in rule into your rules folder under its own id and turns the built-in one off,
    /// so the copy is the one scans use. A copy made before is kept as it is. Returns the copy's file.
    public func editCopy(of id: String) -> URL? {
        guard let item = loaded[id], let custom = config.custom else { return nil }
        let copyID = id + ".copy"
        let file = custom.appendingPathComponent(copyID.replacingOccurrences(of: ".", with: "-"), isDirectory: true)
            .appendingPathComponent("rule.yaml")
        if !FileManager.default.fileExists(atPath: file.path) {
            let lines = item.yaml.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                if line.hasPrefix("id:") { return "id: \(copyID)" }
                if line.hasPrefix("name:") { return "name: \"\(item.rule.name.replacingOccurrences(of: "\"", with: "\\\"")) (copy)\"" }
                return String(line)
            }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            } catch {
                return nil
            }
        }
        setRule(id, on: false)
        reload(findings: findings)
        return file
    }

    public var visible: [RuleRow] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return rules.filter { query.isEmpty || $0.name.lowercased().contains(query) || $0.id.contains(query) }
    }

    /// The visible rules in the chosen order: by category with your own rules last, or one list by size or name.
    public var sections: [Section] {
        let rows = visible
        switch sort {
        case .found:
            return [Section(title: "", rows: rows.sorted { ($0.matchBytes, $1.name) > ($1.matchBytes, $0.name) })]
        case .name:
            return [Section(title: "", rows: rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })]
        case .category:
            let byName = { (a: RuleRow, b: RuleRow) in a.name.localizedStandardCompare(b.name) == .orderedAscending }
            let builtIn = RuleCategory.allCases.compactMap { category -> Section? in
                let inCategory = rows.filter { $0.category == category && $0.source != "Custom" }
                return inCategory.isEmpty ? nil : Section(title: category.title, rows: inCategory.sorted(by: byName))
            }
            let yours = rows.filter { $0.source == "Custom" }.sorted(by: byName)
            return builtIn + (yours.isEmpty ? [] : [Section(title: "Yours", rows: yours)])
        }
    }

    /// The rule file and its fixture results; fixtures run once per reload.
    /// Fixtures create folders and git repositories, so they run off the main thread.
    public func detail(for id: String) async -> RuleDetail? {
        if let cached = detailCache[id] { return cached }
        guard let item = loaded[id], let row = rules.first(where: { $0.id == id }) else { return nil }
        let (passed, total, fixtureError) = await Task.detached { () -> (Int, Int, String?) in
            do {
                let results = try FixtureRunner.run(item)
                return (results.filter(\.passed).count, results.count, nil)
            } catch {
                return (0, 0, "\(error)")
            }
        }.value
        let detail = RuleDetail(
            row: row, description: item.rule.description, version: item.rule.version, yaml: item.yaml,
            file: item.file, fixturesPassed: passed, fixturesTotal: total, fixtureError: fixtureError,
            places: item.rule.find.places, neverRemoves: item.rule.keepIf.map(\.neverRemovesWhen)
        )
        detailCache[id] = detail
        return detail
    }
}
