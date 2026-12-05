import Foundation

/// Some apps ship their own uninstaller, inside the bundle or beside it, for parts only it knows about: drivers, services,
/// licences.
extension AppInventory {
    static let uninstallerFolders = ["Contents/Resources", "Contents/Frameworks", "Contents/Helpers", "Contents/SharedSupport"]

    /// An app inside the bundle with "uninstall" in its name, or one beside it named for this app, like
    /// "Uninstall Sentinel.app". An app that is itself an uninstaller has none.
    static func ownUninstaller(of bundle: URL) -> URL? {
        let name = bundle.deletingPathExtension().lastPathComponent
        guard !name.lowercased().contains("uninstall") else { return nil }
        func apps(in folder: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
                .filter { $0.hasSuffix(".app") && $0.lowercased().contains("uninstall") }
                .map { folder.appendingPathComponent($0) }
        }
        for folder in uninstallerFolders {
            if let found = apps(in: bundle.appendingPathComponent(folder, isDirectory: true)).first { return found }
        }
        return apps(in: bundle.deletingLastPathComponent()).first { $0.lastPathComponent.lowercased().contains(name.lowercased()) }
    }
}
