import Foundation
import Testing

@testable import RuleFormat

@Suite struct ContentChecksTests {
    private func rule(_ find: String) -> String {
        """
        id: caches.example.cache
        name: Example
        version: 1
        category: developer
        description: Example.
        safety: safe
        find:
          paths: ["~/.example/*"]
        \(find)
        """
    }

    private func error(_ find: String) -> String? {
        do {
            _ = try RuleDecoding.decode(yaml: rule(find), file: URL(fileURLWithPath: "/rules/developer/example-cache/rule.yaml"))
            return nil
        } catch let error as RuleError {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    @Test func recordedPathGoneDecodesAndRefusesPathsOutsideTheItem() throws {
        let yaml = rule("  recorded-path-gone:\n    file: workspace.json\n    json-keys: [folder, workspace]")
        let decoded = try RuleDecoding.decode(yaml: yaml, file: URL(fileURLWithPath: "/rules/developer/example-cache/rule.yaml"))
        #expect(decoded.modifiers.recordedPathGone == RecordedPath(file: "workspace.json", jsonKeys: ["folder", "workspace"]))
        #expect(error("  recorded-path-gone:\n    file: ../other.json\n    json-keys: [a]")?.contains("inside the found folder") == true)
        #expect(error("  recorded-path-gone:\n    json-keys: []")?.contains("non-empty list") == true)
    }

    @Test func unlessReferencedNeedsAGroupARefAndHomePaths() throws {
        let good =
            "  unless-referenced:\n    sources:\n      - files: [\"~/.example/settings\"]\n        pattern: '^use = (.+)$'\n"
            + "        required: true\n    matches: [\"{ref}\"]"
        let decoded = try RuleDecoding.decode(yaml: rule(good), file: URL(fileURLWithPath: "/rules/developer/example-cache/rule.yaml"))
        #expect(decoded.modifiers.unlessReferenced?.sources.first?.required == true)
        #expect(decoded.modifiers.unlessReferenced?.againstPath == false)
        #expect(error(good.replacingOccurrences(of: "(.+)", with: ".+"))?.contains("group") == true)
        #expect(error(good.replacingOccurrences(of: "\"{ref}\"", with: "\"x\""))?.contains("{ref}") == true)
        #expect(error(good.replacingOccurrences(of: "~/.example/settings", with: "/etc/settings"))?.contains("~/") == true)
        #expect(error(good + "\n    against: size")?.contains("name or path") == true)
    }
}
