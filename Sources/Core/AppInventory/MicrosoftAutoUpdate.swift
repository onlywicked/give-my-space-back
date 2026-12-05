import Foundation

/// Microsoft AutoUpdate installs updates of the Microsoft apps it knows. An update of one of those is installed through
/// it, as Microsoft asks, not through Homebrew.
enum MicrosoftAutoUpdate {
    static let tool = "/Library/Application Support/Microsoft/MAU2.0/Microsoft AutoUpdate.app/Contents/MacOS/msupdate"
    /// How long AutoUpdate may take to download and install, in seconds.
    static let wait = 1800

    static func installedTool() -> String? { FileManager.default.isExecutableFile(atPath: tool) ? tool : nil }

    /// Each app AutoUpdate knows, by path, with its Application ID, from `msupdate --config --format plist`. The
    /// property list follows a progress line.
    static func registered(inConfig output: String) -> [String: String] {
        guard let start = output.range(of: "<?xml"),
            let plist = try? PropertyListSerialization.propertyList(from: Data(output[start.lowerBound...].utf8), format: nil)
                as? [String: Any],
            let apps = plist["RegisteredApplications"] as? [String: Any]
        else { return [:] }
        return apps.compactMapValues { ($0 as? [String: Any])?["Application ID"] as? String }
    }
}

extension AppUpdates {
    enum AutoUpdateOutcome: Equatable {
        /// AutoUpdate does not know the app.
        case notKnown
        case installed
        case failed(String)
    }

    /// Installs `update` through Microsoft AutoUpdate when it knows the app.
    func upgradeThroughAutoUpdate(_ update: AppUpdate) -> AutoUpdateOutcome {
        guard let tool = autoUpdate, let config = run([tool, "--config", "--format", "plist"]),
            let id = MicrosoftAutoUpdate.registered(inConfig: config.output)[update.app.standardizedFileURL.path]
        else { return .notKnown }
        guard let result = run([tool, "--install", "--apps", id, "--wait", String(MicrosoftAutoUpdate.wait)]), result.status == 0 else {
            return .failed("Microsoft AutoUpdate could not update \(update.name)")
        }
        // AutoUpdate may still be installing when the wait is over; the copy on disk says whether it landed.
        guard let now = Self.version(of: update.app), !AppVersion.isNewer(update.latest, than: now) else {
            return .failed("Microsoft AutoUpdate is still installing \(update.name), check again later")
        }
        return .installed
    }
}
