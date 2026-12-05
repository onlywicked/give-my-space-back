public import Foundation

extension AppInventory {
    /// The Applications folder of each other disk: a real folder, not a link, on a writable volume that is not the
    /// startup disk, so neither the startup disk's other name in /Volumes nor a mounted installer counts.
    public static func externalApplicationFolders(volumes: URL = URL(fileURLWithPath: "/Volumes")) -> [URL] {
        var root = stat()
        guard stat("/", &root) == 0 else { return [] }
        let disks = (try? FileManager.default.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil)) ?? []
        return disks.sorted { $0.path < $1.path }.compactMap { disk in
            let folder = disk.appendingPathComponent("Applications", isDirectory: true)
            var info = stat()
            guard lstat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR, info.st_dev != root.st_dev,
                (try? disk.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly != true
            else { return nil }
            return folder
        }
    }
}

extension InstalledApp {
    func sharingBundleID() -> Self {
        var copy = Self(
            url: url, name: name, bundleID: bundleID, version: version, appBytes: appBytes, lastUsed: lastUsed, leftovers: leftovers,
            isRunning: isRunning, needsDiskAccess: needsDiskAccess, sharesBundleID: true, lockedPlaces: lockedPlaces,
            installed: installed, advisories: advisories, ownUninstaller: ownUninstaller, vendorOnly: vendorOnly)
        copy.fromHomebrew = fromHomebrew
        copy.isExternal = isExternal
        return copy
    }
}

public struct StartupRemovalError: Error, LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}
