import CleanEngine
import RuleFormat

/// A rule that lists things older than an age the person picks, such as old chats that cannot be rebuilt.
public struct AgeChoice: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let description: String
}

extension CleanModel {
    /// The ages offered, in days.
    public static let ages: [(days: Int, title: String)] = [(30, "30 days"), (90, "90 days"), (180, "6 months"), (365, "1 year")]

    func refreshAgeChoices() {
        let settings = config.settings()
        ageChoices = config.loadRules().rules
            .filter { categories.contains($0.rule.category) && $0.rule.modifiers.olderThan != nil && !settings.isEnabled($0.rule) }
            .map { AgeChoice(id: $0.rule.id, name: $0.rule.name, description: $0.rule.description) }
    }

    /// Turns the rule on with this age and scans again, so what it finds shows.
    public func chooseAge(for ruleID: String, days: Int) async {
        try? Settings.update(at: config.settingsURL) { settings in
            settings.ruleAges = (settings.ruleAges ?? [:]).merging([ruleID: "\(days)d"]) { _, new in new }
            settings.rulesOff = settings.rulesOff?.filter { $0 != ruleID }
            settings.rulesOn = Array(Set(settings.rulesOn ?? []).union([ruleID])).sorted()
        }
        refreshAgeChoices()
        await scan()
    }

    /// The description of a rule in this scan, for lines written while it runs.
    func ruleDescription(_ id: String) -> String? { rules.first { $0.rule.id == id }?.rule.description }
    /// The apps a rule is about, for its row's icon.
    func ruleAppIDs(_ id: String) -> [String] { rules.first { $0.rule.id == id }.map { Groups.appIDs(of: $0.rule) } ?? [] }
}
