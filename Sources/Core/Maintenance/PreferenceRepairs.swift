import CoreFoundation

/// Spotlight's list of apps whose results it shows (`EnabledPreferenceRules`), cleared of apps that are gone. Only
/// entries shaped like an app's bundle id count, never Apple's own or Spotlight's built-in categories.
enum SpotlightRules {
    static let domain = "com.apple.Spotlight"
    static let key = "EnabledPreferenceRules"

    static func orphans(in rules: [String], installed: (String) -> Bool) -> [String] {
        rules.filter { looksLikeAppID($0) && !installed($0) }
    }

    /// Reverse-domain like `com.example.App`: two or more parts, none empty, no spaces, a lowercase first part, and
    /// not `com.apple.`.
    static func looksLikeAppID(_ rule: String) -> Bool {
        guard !rule.hasPrefix("com.apple."), !rule.contains(where: \.isWhitespace) else { return false }
        let parts = rule.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, !parts.contains(where: \.isEmpty), let first = parts.first else { return false }
        return first.allSatisfy { $0.isASCII && $0.isLowercase }
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let rules = env.spotlightRules() else { return .skip("None found") }
        let count = orphans(in: rules, installed: env.appInstalled).count
        return count == 0 ? .skip("None found") : .found("\(count) found")
    }

    static func prune(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        let rules = env.spotlightRules() ?? []
        let orphans = Set(orphans(in: rules, installed: env.appInstalled))
        guard !orphans.isEmpty else { return MaintenanceResult(taskID: taskID, succeeded: true, message: "Nothing to remove") }
        guard env.setSpotlightRules(rules.filter { !orphans.contains($0) }) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not change Spotlight’s settings")
        }
        return MaintenanceResult(taskID: taskID, succeeded: true, message: "Removed \(orphans.count)")
    }

    static func readLive() -> [String]? {
        CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [String]
    }

    static func writeLive(_ rules: [String]) -> Bool {
        CFPreferencesSetAppValue(key as CFString, rules as CFArray, domain as CFString)
        return CFPreferencesAppSynchronize(domain as CFString)
    }
}

/// Old tweaks that turn off App Nap for every app or skip checking disk images before they open. Restoring them
/// removes the setting, so macOS's own default applies again.
enum LegacyOverrides {
    /// Each setting: its preferences domain (`kCFPreferencesAnyApplication` for every app) and key.
    static let settings: [(domain: String, key: String)] = [
        (kCFPreferencesAnyApplication as String, "NSAppSleepDisabled"),
        ("com.apple.frameworks.diskimages", "skip-verify"),
        ("com.apple.frameworks.diskimages", "skip-verify-locked"),
        ("com.apple.frameworks.diskimages", "skip-verify-remote"),
    ]

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        let count = env.legacyOverrides().count
        return count == 0 ? .skip("None found") : .found("\(count) found")
    }

    static func restore(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        let set = env.legacyOverrides()
        guard !set.isEmpty else { return MaintenanceResult(taskID: taskID, succeeded: true, message: "Nothing to restore") }
        guard env.clearLegacyOverrides(set) else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not restore the settings")
        }
        return MaintenanceResult(taskID: taskID, succeeded: true, message: "Restored \(set.count)")
    }

    /// The keys set to on.
    static func readLive() -> [String] {
        settings.filter { CFPreferencesGetAppBooleanValue($0.key as CFString, $0.domain as CFString, nil) }.map(\.key)
    }

    static func clearLive(_ keys: [String]) -> Bool {
        let chosen = settings.filter { keys.contains($0.key) }
        for setting in chosen { CFPreferencesSetAppValue(setting.key as CFString, nil, setting.domain as CFString) }
        return Set(chosen.map(\.domain)).allSatisfy { CFPreferencesAppSynchronize($0 as CFString) }
    }
}
