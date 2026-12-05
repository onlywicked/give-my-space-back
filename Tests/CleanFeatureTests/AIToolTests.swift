import SwiftUI
import Testing

@testable import CleanFeature

struct AIToolTests {
    @Test func ruleIDsNameTheirTool() {
        #expect(AITool.name(forRuleID: "ai.claude.worktrees") == "Claude Code")
        #expect(AITool.name(forRuleID: "ai.claude-code.old-chats") == "Claude Code")
        #expect(AITool.name(forRuleID: "ai.claude-desktop.cache") == "Claude")
        #expect(AITool.name(forRuleID: "ai.codex-app.cache") == "Codex")
        #expect(AITool.name(forRuleID: "ai.lmstudio.models") == "LM Studio")
        #expect(AITool.name(forRuleID: "ai.newtool.cache") == "Newtool", "an unknown tool still gets a name")
        #expect(AITool.name(forRuleID: "custom") == "Other")
    }

    @Test func rowsSayWhatHappensAndDropTheToolNameTheirSectionShows() {
        let yarn = "Packages Yarn downloaded before. yarn install downloads them again."
        #expect(FindingGroup.consequence(of: yarn) == "yarn install downloads them again.")
        #expect(FindingGroup.consequence(of: "One sentence only.") == nil)
        let look = FindingGroup.Look(symbol: "sparkle", color: .clear, tool: "Claude Code")
        #expect(look.title("Old Claude Code versions") == "Old versions")
        #expect(look.title("Finished Claude Code worktrees") == "Finished worktrees")
        #expect(look.title("Claude Code") == "Claude Code", "a name that is only the tool stays")
    }

    @Test func keptReasonsReadAsWordsNotCodes() {
        #expect(DoneSummary.SkipReason(reason: "in-use", count: 1).words == "A running process is using the project")
        #expect(DoneSummary.SkipReason(reason: "no longer matches its rule", count: 2).words == "No longer matches its rule")
    }
}
