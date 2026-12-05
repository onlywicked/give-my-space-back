public import Foundation
public import Platform
public import RuleFormat

/// Where everything lives for one run of the engine. Shared by the CLI and the app.
public struct EngineConfig: Sendable {
    public var home: URL
    public var packs: URL?
    public var custom: URL?
    public var projectRoots: [URL]
    public var settingsURL: URL
    public var cacheURL: URL

    public init(home: URL, packs: URL?, custom: URL?, projectRoots: [URL], settingsURL: URL, cacheURL: URL) {
        self.home = home
        self.packs = packs
        self.custom = custom
        self.projectRoots = projectRoots
        self.settingsURL = settingsURL
        self.cacheURL = cacheURL
    }

    /// The folders of `home`, the current user's by default, with built-in packs found by `locateBuiltInPacks`.
    public static func standard(
        home: URL = FileManager.default.homeDirectoryForCurrentUser, packs: URL? = nil, roots: [URL]? = nil
    ) -> Self {
        Self(
            home: home,
            packs: packs ?? locateBuiltInPacks(),
            custom: RuleLoader.customFolder(home: home),
            projectRoots: roots ?? Matcher.defaultProjectRoots(home: home),
            settingsURL: Settings.url(home: home),
            cacheURL: ScanCache.url(home: home)
        )
    }

    /// `GMSB_RULES`, then a `rules` folder beside the app or CLI install, then the repo checkout `swift run` builds from.
    public static func locateBuiltInPacks(executable: URL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath())
        -> URL?
    {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["GMSB_RULES"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("rules", isDirectory: true),
            fm.fileExists(atPath: bundled.path)
        {
            return bundled
        }
        let share = executable.deletingLastPathComponent().appendingPathComponent("../share/givemyspaceback/rules").standardizedFileURL
        if fm.fileExists(atPath: share.path) { return share }
        var dir = executable.deletingLastPathComponent()
        for _ in 0..<8 {
            let rules = dir.appendingPathComponent("rules", isDirectory: true)
            if fm.fileExists(atPath: dir.appendingPathComponent("Package.swift").path), fm.fileExists(atPath: rules.path) {
                return rules
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }

    public var safety: PathSafety { PathSafety(home: home, userFolders: PathSafety.liveUserFolders) }
    /// The Never Clean list, beside the settings file.
    public var protectedURL: URL { settingsURL.deletingLastPathComponent().appendingPathComponent("protected.json") }

    /// Throws when the list exists but cannot be read; callers stop instead of cleaning without it.
    public func protectedItems() throws -> ProtectedItems { try ProtectedItems.load(from: protectedURL, home: home) }
    public var matcher: Matcher { Matcher(home: home, projectRoots: projectRoots, safety: safety) }
    /// The rules, with any age the person chose for one in place of the rule's own, so scanning and the check before
    /// removal agree.
    public func loadRules() -> (rules: [LoadedRule], errors: [RuleError]) {
        let (rules, errors) = RuleLoader.load(packs: packs, custom: custom)
        let ages = settings().ruleAges ?? [:]
        guard !ages.isEmpty else { return (rules, errors) }
        return (
            rules.map { loaded in
                guard let text = ages[loaded.rule.id], loaded.rule.modifiers.olderThan != nil,
                    let age = try? RuleDuration(parsing: text)
                else { return loaded }
                var loaded = loaded
                loaded.rule.modifiers.olderThan = age
                return loaded
            }, errors
        )
    }
    public func settings() -> Settings { Settings.load(from: settingsURL) }

    /// The rules a scan runs: loaded rules that are switched on.
    public func scanRules() -> [LoadedRule] {
        let settings = settings()
        return loadRules().rules.filter { settings.isEnabled($0.rule) }
    }
}
