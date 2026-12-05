public import Foundation

public enum RuleSource: Equatable, Sendable, Codable {
    case pack(String)
    case custom

    /// Short label for people: "Built-in" for this repo's `rules` pack, else the pack name, or "Custom".
    public var label: String {
        switch self {
        case .pack(let name): name == "rules" ? "Built-in" : name
        case .custom: "Custom"
        }
    }
}

public struct LoadedRule: Sendable {
    public var rule: Rule
    public let source: RuleSource
    public let file: URL
    public let fixtures: [URL]
    /// The rule file text, shown by explain and the Rules tab.
    public let yaml: String

    package init(rule: Rule, source: RuleSource, file: URL, fixtures: [URL], yaml: String) {
        self.rule = rule
        self.source = source
        self.file = file
        self.fixtures = fixtures
        self.yaml = yaml
    }
}

public enum RuleLoader {
    /// The custom rules folder for the current user.
    public static var defaultCustomFolder: URL { customFolder(home: FileManager.default.homeDirectoryForCurrentUser) }

    /// The custom rules folder in `home`.
    public static func customFolder(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/GiveMySpaceBack/Rules", isDirectory: true)
    }

    /// Loads rule packs (`<packs>/<category>/<slug>/rule.yaml`) and custom rules (`<custom>/<slug>/rule.yaml`).
    /// A bad file never hides the others; duplicate ids are dropped with one error naming every file.
    public static func load(packs: URL?, custom: URL?) -> (rules: [LoadedRule], errors: [RuleError]) {
        var loaded: [LoadedRule] = []
        var errors: [RuleError] = []

        if let packs {
            let packName = packs.standardizedFileURL.lastPathComponent
            for file in ruleFiles(in: packs, depth: 2) {
                switch decode(file) {
                case .failure(let error): errors.append(error)
                case .success(let (rule, yaml)):
                    let slugFolder = file.deletingLastPathComponent()
                    let categoryFolder = slugFolder.deletingLastPathComponent().lastPathComponent
                    let expectedSlug = rule.id.split(separator: ".").dropFirst().joined(separator: "-")
                    if categoryFolder != rule.category.rawValue || slugFolder.lastPathComponent != expectedSlug {
                        errors.append(
                            RuleError(
                                file: file,
                                message: "folder must be \(rule.category.rawValue)/\(expectedSlug) for rule \(rule.id)"
                            ))
                        continue
                    }
                    loaded.append(
                        LoadedRule(rule: rule, source: .pack(packName), file: file, fixtures: fixtures(in: slugFolder), yaml: yaml))
                }
            }
        }

        if let custom {
            for file in ruleFiles(in: custom, depth: 1) {
                switch decode(file) {
                case .failure(let error): errors.append(error)
                case .success(let (rule, yaml)):
                    loaded.append(
                        LoadedRule(
                            rule: rule, source: .custom, file: file, fixtures: fixtures(in: file.deletingLastPathComponent()), yaml: yaml))
                }
            }
        }

        let byID = Dictionary(grouping: loaded, by: \.rule.id)
        var unique: [LoadedRule] = []
        for rule in loaded {
            guard let group = byID[rule.rule.id] else { continue }
            if group.count == 1 {
                unique.append(rule)
            } else if group.first?.file == rule.file {
                errors.append(
                    RuleError(
                        file: rule.file,
                        message: "duplicate rule id \(rule.rule.id) in " + group.map(\.file.path).joined(separator: " and ")
                    ))
            }
        }
        return (unique, errors)
    }

    private static func decode(_ file: URL) -> Result<(Rule, String), RuleError> {
        do {
            let yaml = try String(contentsOf: file, encoding: .utf8)
            return .success((try RuleDecoding.decode(yaml: yaml, file: file), yaml))
        } catch let error as RuleError {
            return .failure(error)
        } catch {
            return .failure(RuleError(file: file, message: "cannot read: \(error.localizedDescription)"))
        }
    }

    /// `rule.yaml` files exactly `depth` folders below `root`, sorted by path.
    private static func ruleFiles(in root: URL, depth: Int) -> [URL] {
        var folders = [root]
        for _ in 0..<depth {
            folders = folders.flatMap(subfolders)
        }
        return
            folders
            .map { $0.appendingPathComponent("rule.yaml") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
    }

    private static func subfolders(of url: URL) -> [URL] {
        let items =
            (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            )) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static func fixtures(in ruleFolder: URL) -> [URL] {
        let folder = ruleFolder.appendingPathComponent("fixtures", isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "yaml" }.sorted { $0.path < $1.path }
    }
}
