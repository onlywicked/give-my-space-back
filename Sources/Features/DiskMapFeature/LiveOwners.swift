import AppKit
public import FolderNotes
import Platform

/// Finds folders' owners on this Mac: installed apps by bundle id, and by the developer team that signed them; apps
/// the catalog knows by id when they are not installed.
public enum LiveOwners {
    /// Each folder name with whether its place holds only apps' folders.
    public static let lookup: @Sendable ([(name: String, onlyApps: Bool)]) -> [String: FolderOwner] = { folders in
        var owners: [String: FolderOwner] = [:]
        for folder in folders {
            // A group an installed app declares in its signature is that app's, whatever its name says.
            if let app = installed.groups[folder.name] {
                owners[folder.name] = .app(app)
                continue
            }
            owners[folder.name] = FolderOwners.owner(
                of: folder.name, appName: appName, teams: teams, onlyApps: folder.onlyApps, makers: installed.makers,
                knownName: { catalog?.appName(bundleID: $0) })
        }
        return owners
    }

    static let catalog = FolderCatalog.builtIn(home: FileManager.default.homeDirectoryForCurrentUser)
    /// Installed apps' teams first, then teams the catalog knows.
    static let teams = installed.teams.merging(catalog?.teamNames ?? [:]) { installed, _ in installed }

    static func appName(_ id: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { $0.deletingPathExtension().lastPathComponent }
    }

    /// Each team that signed an app in /Applications with that app's name, and the makers of those apps by the first
    /// two parts of their ids: read once per launch.
    static let installed: (teams: [String: String], makers: Set<String>, groups: [String: String]) = {
        let folder = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let apps = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "app" }.sorted { $0.path < $1.path }
        var teams: [String: String] = [:]
        var makers = Set<String>()
        var groups: [String: String] = [:]
        for app in apps {
            for group in Signing.applicationGroups(of: app) where groups[group] == nil {
                groups[group] = app.deletingPathExtension().lastPathComponent
            }
            if let id = Bundle(url: app)?.bundleIdentifier {
                makers.insert(id.split(separator: ".").prefix(2).joined(separator: ".").lowercased())
            }
            guard let team = Signing.teamID(of: app), teams[team] == nil else { continue }
            teams[team] = app.deletingPathExtension().lastPathComponent
        }
        return (teams, makers, groups)
    }()
}
