/// The app a folder named for one belongs to, for notes with `owner: from-name`.
public enum FolderOwner: Equatable, Sendable {
    case app(String)
    /// Named for an app that is not installed: likely left behind. The app's name when the catalog knows it.
    case notInstalled(String?)
}

public enum FolderOwners {
    /// The owner of a folder named `segment`, like `us.zoom.xos`, `group.com.example.App`, `TEAMID.group` or
    /// `com.example.App.savedState`. `appName` names the installed app with a bundle id; `teams` names an installed
    /// app by the developer team that signed it; `knownName` names an app the catalog knows by id. Nil when the name is
    /// not an app's: macOS's own services, tools' folders like `Homebrew`, or a team that signed nothing installed.
    /// `onlyApps` says every folder in this place is named for an app, like sandboxes, so a name with no installed app
    /// was left behind; elsewhere, like Caches, tools use such names too, so no app means no owner.
    /// `makers` are the first two parts of installed apps' ids, like `com.utmapp`: a folder of such a maker with no
    /// app of its own, like a helper's sandbox, is never called left behind.
    public static func owner(
        of segment: String,
        appName: (String) -> String?,
        teams: [String: String],
        onlyApps: Bool = true,
        makers: Set<String> = [],
        knownName: (String) -> String? = { _ in nil }
    ) -> FolderOwner? {
        var id = segment
        for suffix in [".savedState", ".binarycookies"] where id.hasSuffix(suffix) { id = String(id.dropLast(suffix.count)) }
        if id.hasPrefix("group.") { id = String(id.dropFirst("group.".count)) }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if let first = parts.first, parts.count > 1, first.count == 10,
            first.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) })
        {
            return teams[first].map(FolderOwner.app)
        }
        guard parts.count >= 3, !parts.contains(where: \.isEmpty), !id.contains(" ") else { return nil }
        // macOS's own services and apps, including the older names some of them still use.
        let lower = id.lowercased()
        guard !lower.hasPrefix("com.apple."), !lower.hasPrefix("is.workflow."), !parts.map({ $0.lowercased() }).contains("apple")
        else { return nil }
        for count in stride(from: parts.count, through: 2, by: -1) {
            if let name = appName(parts.prefix(count).joined(separator: ".")) { return .app(name) }
        }
        let maker = parts.prefix(2).joined(separator: ".").lowercased()
        let leftBehind = onlyApps && !makers.contains(maker)
        // An app the catalog knows by id is named even when it is not installed.
        for count in stride(from: parts.count, through: 2, by: -1) {
            if let name = knownName(parts.prefix(count).joined(separator: ".")) { return leftBehind ? .notInstalled(name) : .app(name) }
        }
        return leftBehind ? .notInstalled(nil) : nil
    }
}
