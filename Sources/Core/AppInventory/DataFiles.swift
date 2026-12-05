public import Foundation

/// The data files shipped with the app, like `app-leftovers.yaml`.
public enum DataFiles {
    /// `GMSB_DATA`, then a `data` folder in the app bundle or beside the CLI install, then the package checkout.
    public static func locate(
        _ name: String, executable: URL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    ) -> URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["GMSB_DATA"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true).appendingPathComponent(name)
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("data/\(name)"), fm.fileExists(atPath: bundled.path) {
            return bundled
        }
        let share = executable.deletingLastPathComponent().appendingPathComponent("../share/givemyspaceback/data/\(name)")
        if fm.fileExists(atPath: share.standardizedFileURL.path) { return share.standardizedFileURL }
        // Run from the package, like `swift test` or `swift run gmsb`: the checkout is the current folder.
        let current = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        if fm.fileExists(atPath: current.appendingPathComponent("Package.swift").path),
            fm.fileExists(atPath: current.appendingPathComponent("data/\(name)").path)
        {
            return current.appendingPathComponent("data/\(name)")
        }
        var dir = executable.deletingLastPathComponent()
        for _ in 0..<8 {
            let file = dir.appendingPathComponent("data/\(name)")
            if fm.fileExists(atPath: dir.appendingPathComponent("Package.swift").path), fm.fileExists(atPath: file.path) { return file }
            dir.deleteLastPathComponent()
        }
        return nil
    }
}
