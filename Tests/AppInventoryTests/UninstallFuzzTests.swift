import Foundation
import Platform
import TestSupport
import Testing

@testable import AppInventory

/// Uninstalling or clearing an app's data given leftovers no scan found: random paths, paths that climb out with `..`,
/// links out of the home, other apps' files. Only the app and its own leftovers ever go, and nothing outside.
@Suite(.serialized) struct UninstallFuzzTests {
    private func plain(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path }

    private func files(under root: URL) -> Set<String> {
        let paths = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        return Set(paths.map { plain(root.appendingPathComponent($0).standardizedFileURL.path) })
    }

    private func makeApp(_ root: TempDir, _ name: String, id: String) throws {
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "bin", "CFBundleShortVersionString": "1.0"]
        try root.mkdir("Applications/\(name).app/Contents/MacOS")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: root.path("Applications/\(name).app/Contents/Info.plist"))
        try root.write("Applications/\(name).app/Contents/MacOS/bin", "b")
    }

    @Test func forgedLeftoversNeverTakeAnythingButTheAppsOwn() throws {
        var fuzz = Fuzz(seed: 43)
        var removedSome = false
        for _ in 0..<max(3, Fuzz.rounds / 30) {
            let root = try TempDir()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", "p")
            try makeApp(root, "Mine", id: "com.example.mine")
            try makeApp(root, "Other", id: "com.example.other")
            try root.write("home/Library/Caches/com.example.mine/c.bin", "c")
            try root.write("home/Library/Caches/com.example.other/c.bin", "o")
            try root.write("home/Documents/thesis.txt", "t")
            try FileManager.default.createSymbolicLink(
                at: root.path("home/Library/Caches/com.example.mine.link"), withDestinationURL: outside.path("keep"))
            let inventory = AppInventory(
                applicationFolders: [root.path("Applications")], home: root.path("home"), fullDiskAccess: true,
                trash: .folder(root.path("Trash")))
            let mine = try #require(inventory.scan(state: FixedSystemState()).first { $0.bundleID == "com.example.mine" })
            let own = Set([mine.url.path] + mine.leftovers.map(\.url.path)).map(plain)
            let targets = [
                root.path("home/Documents"), root.path("home/Documents/thesis.txt"), root.path("Applications/Other.app"),
                root.path("home/Library/Caches/com.example.other"), root.path("home/Library/Caches/com.example.mine/../com.example.other"),
                root.path("home/Library/Caches/com.example.mine.link"), outside.path("keep"), root.path("home"), root.url,
            ]
            let forged = (0..<8).map { _ in
                fuzz.bool() ? fuzz.pick(targets) : URL(fileURLWithPath: fuzz.path(under: root.path("home").path))
            }
            let chosen = (forged + (fuzz.bool() ? mine.leftovers.map(\.url) : [])).shuffled(using: &fuzz)
            let before = files(under: root.path("Applications")).union(files(under: root.path("home")))

            _ =
                fuzz.bool()
                ? inventory.uninstall(mine, leftovers: chosen, state: FixedSystemState())
                : inventory.clearData(of: mine, leftovers: chosen, state: FixedSystemState())

            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
            let after = files(under: root.path("Applications")).union(files(under: root.path("home")))
            removedSome = removedSome || !before.subtracting(after).isEmpty
            for path in before.subtracting(after) {
                #expect(own.contains { path == $0 || path.hasPrefix($0 + "/") }, "\(path) went, and it is not the app's")
            }
        }
        #expect(removedSome, "the app's own files were removed in some rounds, so the checks above were tested")
    }
}
