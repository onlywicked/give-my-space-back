import Foundation
import Testing

@testable import RuleFormat

private let file = URL(fileURLWithPath: "/rules/developer/nextjs-build-output/rule.yaml")

private let nextjsYAML = """
    id: dev.nextjs.build-output
    name: Next.js build output
    version: 3
    category: developer
    description: >-
      Next.js build output. Running next build or next dev creates it again.
    safety: safe
    rebuild: next build

    find:
      directory: .next
      next-to-any:
        - next.config.js
        - next.config.mjs
        - next.config.ts

    keep-if:
      - git-tracked
      - in-use
      - opened-within: 7d
    """

private func decodeError(_ yaml: String) -> String? {
    do {
        _ = try RuleDecoding.decode(yaml: yaml, file: file)
        return nil
    } catch let error as RuleError {
        return error.message
    } catch {
        return "unexpected error: \(error)"
    }
}

@Suite struct RuleDecodingTests {
    @Test func decodesNextjsExample() throws {
        let rule = try RuleDecoding.decode(yaml: nextjsYAML, file: file)
        #expect(
            rule
                == Rule(
                    id: "dev.nextjs.build-output",
                    name: "Next.js build output",
                    version: 3,
                    category: .developer,
                    description: "Next.js build output. Running next build or next dev creates it again.",
                    safety: .safe,
                    rebuild: "next build",
                    find: .directory(name: ".next", nextToAny: ["next.config.js", "next.config.mjs", "next.config.ts"]),
                    keepIf: [.gitTracked, .inUse, .openedWithin(RuleDuration(seconds: 604_800))]
                ))
    }

    @Test func decodesLinkedFromGuard() throws {
        let yaml = nextjsYAML.replacingOccurrences(of: "  - git-tracked", with: "  - linked-from: ~/.local/bin/claude")
        let rule = try RuleDecoding.decode(yaml: yaml, file: file)
        #expect(rule.keepIf.first == .linkedFrom("~/.local/bin/claude"))
        let outside = nextjsYAML.replacingOccurrences(of: "  - git-tracked", with: "  - linked-from: /usr/local/bin/claude")
        #expect(decodeError(outside)?.contains("linked-from") == true)
    }

    @Test func enabledFalseDecodes() throws {
        #expect(try RuleDecoding.decode(yaml: nextjsYAML, file: file).enabledByDefault)
        let off = try RuleDecoding.decode(yaml: nextjsYAML + "\nenabled: false\n", file: file)
        #expect(!off.enabledByDefault)
        #expect(decodeError(nextjsYAML + "\nenabled: sometimes\n")?.contains("enabled") == true)
    }

    @Test func manualRulesNameTheToolThatManagesThem() throws {
        let yaml = nextjsYAML.replacingOccurrences(of: "safety: safe", with: "safety: manual\nmanage: docker system prune")
        let rule = try RuleDecoding.decode(yaml: yaml, file: file)
        #expect(rule.safety == .manual)
        #expect(rule.manage == "docker system prune")
        #expect(decodeError(nextjsYAML.replacingOccurrences(of: "safety: safe", with: "safety: risky"))?.contains("manual") == true)
    }

    @Test func ownerNotInstalledDecodes() throws {
        let yaml = nextjsYAML.replacingOccurrences(
            of: "  directory: .next\n  next-to-any:\n    - next.config.js\n    - next.config.mjs\n    - next.config.ts",
            with: "  paths: [~/Library/Caches/*]\n  owner-not-installed: true")
        let rule = try RuleDecoding.decode(yaml: yaml, file: file)
        #expect(rule.modifiers.ownerNotInstalled)
        #expect(
            decodeError(yaml.replacingOccurrences(of: "owner-not-installed: true", with: "owner-not-installed: maybe"))?.contains(
                "owner-not-installed") == true)
    }

    @Test func oldCategoryNamesStillLoad() throws {
        let old = try RuleDecoding.decode(
            yaml: nextjsYAML.replacingOccurrences(of: "category: developer", with: "category: caches"), file: file)
        #expect(old.category == .appCaches)
        #expect(RuleCategory(name: "maintenance") == .system)
        #expect(RuleCategory(name: "nonsense") == nil)
    }

    @Test func rejectsUnknownKey() {
        let yaml = nextjsYAML.replacingOccurrences(of: "keep-if:", with: "keep_if:")
        let message = decodeError(yaml)
        #expect(message?.contains("unknown key \"keep_if\"") == true)
    }

    @Test func rejectsBothFindForms() {
        let yaml = nextjsYAML.replacingOccurrences(of: "  directory: .next", with: "  paths: [~/x]\n  directory: .next")
        let message = decodeError(yaml)
        #expect(message?.contains("find") == true)
    }

    @Test func rejectsDirectoryWithoutMarkers() {
        let yaml = nextjsYAML.replacingOccurrences(
            of: "  next-to-any:\n    - next.config.js\n    - next.config.mjs\n    - next.config.ts\n",
            with: ""
        )
        let message = decodeError(yaml)
        #expect(message?.contains("next-to-any") == true)
    }

    @Test func rejectsPathNotUnderHome() {
        let yaml = nextjsYAML.replacingOccurrences(
            of: "  directory: .next\n  next-to-any:\n    - next.config.js\n    - next.config.mjs\n    - next.config.ts\n",
            with: "  paths: [/tmp/x]\n"
        )
        let message = decodeError(yaml)
        #expect(message?.contains("must start with ~/") == true)
    }

    @Test func rejectsBadId() {
        let yaml = nextjsYAML.replacingOccurrences(of: "id: dev.nextjs.build-output", with: "id: Dev.Next")
        #expect(decodeError(yaml) != nil)
    }

    @Test func rejectsBadCategoryAndSafety() {
        #expect(decodeError(nextjsYAML.replacingOccurrences(of: "category: developer", with: "category: stuff")) != nil)
        #expect(decodeError(nextjsYAML.replacingOccurrences(of: "safety: safe", with: "safety: maybe")) != nil)
    }

    @Test func decodesPathsAndAppRunning() throws {
        let yaml = """
            id: caches.gradle.caches
            name: Gradle caches
            version: 1
            category: caches
            description: Gradle downloads these again.
            safety: safe
            find:
              paths: [~/.gradle/caches]
            keep-if:
              - app-running: com.google.android.studio
            """
        let rule = try RuleDecoding.decode(yaml: yaml, file: file)
        #expect(rule.find == .paths(["~/.gradle/caches"]))
        #expect(rule.keepIf == [.appRunning(bundleID: "com.google.android.studio")])
        #expect(rule.rebuild == nil)
    }

    @Test func durationParsing() throws {
        #expect(try RuleDuration(parsing: "12h").seconds == 43_200)
        #expect(try RuleDuration(parsing: "7d").seconds == 604_800)
        #expect(try RuleDuration(parsing: "4w").seconds == 2_419_200)
        #expect(throws: (any Error).self) { try RuleDuration(parsing: "7") }
        #expect(throws: (any Error).self) { try RuleDuration(parsing: "7m") }
    }

    @Test func adminRulesNameOnlyAllowedSystemPlaces() throws {
        func yaml(_ admin: String, _ path: String) -> String {
            """
            id: system.logs
            name: System logs
            version: 1
            category: system
            description: Old logs.
            safety: safe
            \(admin)
            find:
              paths: ["\(path)"]
            """
        }
        let rule = try RuleDecoding.decode(yaml: yaml("admin: true", "/private/var/log/*.gz"), file: file)
        #expect(rule.admin)
        #expect(decodeError(yaml("", "/private/var/log/*.gz"))?.contains("must start with ~/") == true)
        #expect(decodeError(yaml("admin: true", "/System/Library/*"))?.contains("not a place admin rules may clean") == true)
        #expect(decodeError(yaml("admin: true", "~/Library/Caches/x"))?.contains("not a place admin rules may clean") == true)
    }

    @Test func sizeOnlyRulesMayNameSystemPlacesShownForSize() throws {
        func yaml(_ safety: String, _ path: String) -> String {
            """
            id: dev.simulator-runtimes
            name: Simulator runtimes
            version: 1
            category: developer
            description: Runtimes.
            safety: \(safety)
            find:
              paths: ["\(path)"]
            """
        }
        let shown = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"
        #expect(try RuleDecoding.decode(yaml: yaml("manual", shown), file: file).safety == .manual)
        #expect(decodeError(yaml("safe", shown))?.contains("must start with ~/") == true, "never one that cleans")
        #expect(decodeError(yaml("manual", "/System/Library/CoreServices"))?.contains("must start with ~/") == true)
        #expect(try RuleDecoding.decode(yaml: yaml("manual", "~/Library/Mobile Documents"), file: file).safety == .manual)
        #expect(decodeError(yaml("check-first", "~/Library/Mobile Documents"))?.contains("shown for size") == true)
    }
}
