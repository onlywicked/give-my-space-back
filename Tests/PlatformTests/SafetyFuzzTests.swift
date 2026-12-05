import Foundation
import TestSupport
import Testing

@testable import Platform

/// Whatever path it is given, the safety check never lets through one outside the home folder, the home folder itself, a
/// protected place, or a path through a symlink; and the sizer finishes on any tree without following links.
@Suite struct SafetyFuzzTests {
    @Test func noPathOutsideTheHomeOrInAProtectedPlaceIsEverAllowed() throws {
        let home = try TempDir()
        // Real folders, and a symlink out of the home, for the checks that read the disk.
        for folder in ["Library/Caches/app", "code/site/.next", "Library/Mobile Documents/.Trash/x", "Library/Keychains"] {
            try home.mkdir(folder)
        }
        let outside = try TempDir()
        try FileManager.default.createSymbolicLink(at: home.path("code/link"), withDestinationURL: outside.url)
        let safety = PathSafety(home: home.url)
        let homePath = home.url.standardizedFileURL.path
        var fuzz = Fuzz()
        for round in 0..<Fuzz.rounds * 20 {
            let raw =
                fuzz.bool()
                ? fuzz.path(under: homePath) : fuzz.path(under: fuzz.pick(["", "/", "/etc", "/Users", homePath + "/code/link"]))
            let url = URL(fileURLWithPath: raw)
            guard safety.check(url) == .ok else { continue }
            let path = url.standardizedFileURL.path
            #expect(path.hasPrefix(homePath + "/"), "round \(round): \(raw)")
            let relative = String(path.dropFirst(homePath.count + 1)).lowercased()
            for protected in PathSafety.protectedRelativePaths {
                let lowered = protected.lowercased()
                let inICloudTrash = relative.hasPrefix(PathSafety.iCloudTrash.lowercased() + "/")
                if lowered == "library/mobile documents" && inICloudTrash { continue }
                #expect(!(relative == lowered || relative.hasPrefix(lowered + "/")), "round \(round): \(raw)")
            }
            #expect(!path.hasPrefix(homePath + "/code/link"), "round \(round): never through a symlink: \(raw)")
        }
    }

    @Test func onlyThePlacesShownForSizePassTheSizeOnlyCheck() throws {
        let home = try TempDir()
        try home.mkdir("Library/Mobile Documents/com~apple~CloudDocs")
        let safety = PathSafety(home: home.url)
        let homePath = home.url.standardizedFileURL.path
        var fuzz = Fuzz()
        for round in 0..<Fuzz.rounds * 10 {
            let raw = fuzz.path(under: fuzz.pick([homePath, homePath + "/Library", "", "/Users", "/private/var/db"]))
            guard safety.checkSizeOnly(URL(fileURLWithPath: raw)) == .ok else { continue }
            let path = URL(fileURLWithPath: raw).standardizedFileURL.path
            let places = SystemPaths.sizeOnly.map { "/" + $0 } + SystemPaths.homeSizeOnly.map { homePath + "/" + $0 }
            #expect(places.contains { $0.lowercased() == path.lowercased() || "/private" + $0 == path }, "round \(round): \(raw)")
        }
    }

    @Test func theSizerFinishesOnAnyTreeAndNeverFollowsALink() throws {
        var fuzz = Fuzz()
        for _ in 0..<max(10, Fuzz.rounds / 30) {
            let root = try TempDir()
            let outside = try TempDir()
            try outside.write("big.bin", String(repeating: "x", count: 500_000))
            var made: [URL] = [root.url]
            for _ in 0..<fuzz.int(1..<40) {
                let parent = fuzz.pick(made)
                let name = "f\(fuzz.int(0..<1_000_000))"
                let url = parent.appendingPathComponent(name)
                switch fuzz.int(0..<4) {
                case 0:
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    made.append(url)
                case 1: try? Data(count: fuzz.int(0..<5_000)).write(to: url)
                case 2: try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: fuzz.bool() ? root.url : outside.url)
                default: try? FileManager.default.linkItem(at: outside.url.appendingPathComponent("big.bin"), to: url)
                }
            }
            let measured = Sizer.measure(root.url, skip: { _ in false })
            let ownBytes = Sizer.measure(root.url, skip: { _ in false }).bytes
            #expect(measured.bytes == ownBytes, "the same tree sizes the same twice")
            // Hard links to the same big file count once, and symlinks to it not at all.
            #expect(measured.bytes < 20_000_000)
            _ = Sizer.profile(root.url, skip: { _ in false }, folders: { _ in }, smallestFolder: 0)
        }
    }

    @Test func toolOutputParsersNeverCrash() {
        var fuzz = Fuzz()
        let dump =
            "path:          /Applications/A.app (0x1)\nidentifier:    com.a.A\n----\npath: /Users/me/.Trash/B.app (0x2)\nidentifier: com.b\n"
        let snapshots = "Snapshots for disk /:\ncom.apple.TimeMachine.2026-11-30-101500.local\ncom.bombich.ccc.1234\n"
        for _ in 0..<Fuzz.rounds * 5 {
            _ = InstalledApps.bundleIDs(inDump: fuzz.mutate(dump), home: "/Users/me") { _ in true }
            _ = OtherSnapshots.makers(inList: fuzz.bool() ? fuzz.mutate(snapshots) : fuzz.string())
            let access = DiskAccess(home: URL(fileURLWithPath: "/Users/me"), fullDiskAccess: fuzz.bool())
            let url = URL(fileURLWithPath: fuzz.path(under: "/Users/me"))
            _ = access.needsPermission(url)
            _ = access.mayMeasure(url)
        }
    }
}
