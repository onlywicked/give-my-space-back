import Foundation
import Testing

@testable import Maintenance

@Suite struct JSONTextTests {
    private let text = """
        {
          "theme": "dark",
          "mcpServers": {
            "old": { "command": "/gone/bin/old", "args": ["a, b", "}"] },
            "keep": { "command": "npx" },
            "last": { "command": "/gone/last" }
          },
          "hooks": {
            "Stop": [
              { "hooks": [ { "command": "a" }, { "command": "b" } ] },
              { "hooks": [ { "command": "c" } ] }
            ]
          }
        }
        """

    @Test func removesAMemberAndKeepsTheRestAsWritten() throws {
        let out = try #require(JSONText.removing([.key("mcpServers"), .key("old")], from: text))
        #expect(!out.contains("\"old\""))
        #expect(out.contains("    \"keep\": { \"command\": \"npx\" },\n"), "the next line keeps its indent and comma")
        #expect(out.contains("\"theme\": \"dark\","))
    }

    @Test func removesTheLastMemberWithTheCommaBeforeIt() throws {
        let out = try #require(JSONText.removing([.key("mcpServers"), .key("last")], from: text))
        #expect(out.contains("\"keep\": { \"command\": \"npx\" }\n  },"))
    }

    @Test func removesTheOnlyMemberLeavingAnEmptyObject() throws {
        let once = try #require(JSONText.removing([.key("mcpServers"), .key("old")], from: text))
        let twice = try #require(JSONText.removing([.key("mcpServers"), .key("keep")], from: once))
        let thrice = try #require(JSONText.removing([.key("mcpServers"), .key("last")], from: twice))
        #expect(thrice.contains("\"mcpServers\": {},"))
    }

    @Test func removesArrayElements() throws {
        let out = try #require(JSONText.removing([.key("hooks"), .key("Stop"), .index(0), .key("hooks"), .index(1)], from: text))
        #expect(out.contains("{ \"hooks\": [ { \"command\": \"a\" } ] },"))
        let group = try #require(JSONText.removing([.key("hooks"), .key("Stop"), .index(1)], from: text))
        #expect(!group.contains("\"c\""))
    }

    @Test func aMissingPathOrBrokenTextGivesNothing() {
        #expect(JSONText.removing([.key("mcpServers"), .key("nope")], from: text) == nil)
        #expect(JSONText.removing([.key("theme"), .key("x")], from: text) == nil)
        #expect(JSONText.removing([.key("a")], from: "{ \"a\": ") == nil)
    }

    @Test func everyResultMeansTheSameAsRemovingTheKeyFromTheParsedFile() throws {
        for path: [JSONText.Step] in [[.key("mcpServers"), .key("old")], [.key("theme")], [.key("hooks")]] {
            let out = try #require(JSONText.removing(path, from: text))
            #expect(JSONText.isExactly(original: text, minus: path, edited: out))
        }
        #expect(!JSONText.isExactly(original: text, minus: [.key("theme")], edited: text))
    }
}
