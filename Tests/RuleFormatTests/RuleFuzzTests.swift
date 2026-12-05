import Foundation
import Platform
import TestSupport
import Testing

@testable import RuleFormat

/// Broken rule files never crash the decoder, and a rule it accepts never names a place it refuses.
@Suite struct RuleFuzzTests {
    private let rulesFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("rules")

    @Test func brokenRuleFilesAreRefusedOrStaySafe() throws {
        let files = (FileManager.default.enumerator(at: rulesFolder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.lastPathComponent == "rule.yaml" }
        let texts = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(texts.count > 200)
        var fuzz = Fuzz()
        for round in 0..<Fuzz.rounds {
            let yaml = fuzz.mutate(fuzz.pick(texts))
            guard let rule = try? RuleDecoding.decode(yaml: yaml, file: URL(fileURLWithPath: "/r/x/rule.yaml")) else { continue }
            guard case .paths(let paths) = rule.find else { continue }
            for path in paths {
                let allowed =
                    path.hasPrefix("~/") || path.hasPrefix("%user-folders/")
                    || (rule.admin && SystemPaths.allows(pattern: path))
                    || (rule.safety == .manual && SystemPaths.allowsSizeOnly(pattern: path))
                #expect(allowed, "round \(round): \(path)")
                #expect(!path.split(separator: "/").contains(".."), "round \(round): \(path)")
            }
        }
    }
}
