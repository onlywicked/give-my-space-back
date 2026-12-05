public import Foundation

/// Which installed app an installer file is for, from its name: "Postman-osx-12.27.5-arm64.dmg" is Postman's.
public enum InstallerMatch {
    /// The app whose name, letters and digits only, is exactly the installer's first words joined: "googlechrome.dmg" and
    /// "Google Chrome 131.dmg" are Google Chrome's, but "Archive Utility.dmg" is not Arc's. The longest name wins.
    public static func app(forInstaller file: String, apps: [String]) -> String? {
        let stem = (file as NSString).deletingPathExtension
        let words = stem.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var prefixes: Set<String> = []
        var joined = ""
        for word in words {
            joined += word
            prefixes.insert(joined)
        }
        return apps.filter { app in
            let name = normalized(app)
            return name.count >= 2 && prefixes.contains(name)
        }
        .max { normalized($0).count < normalized($1).count }
    }

    static func normalized(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Names of the apps in /Applications and ~/Applications, and one folder down in each.
    public static func installedAppNames(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let fm = FileManager.default
        var names: [String] = []
        for root in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
            let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for item in items {
                if item.pathExtension == "app" {
                    names.append(item.deletingPathExtension().lastPathComponent)
                } else {
                    let inner = (try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)) ?? []
                    names += inner.filter { $0.pathExtension == "app" }.map { $0.deletingPathExtension().lastPathComponent }
                }
            }
        }
        return names
    }
}
