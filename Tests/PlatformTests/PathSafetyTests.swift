import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct PathSafetyTests {
    @Test func insideHomeIsOk() throws {
        let home = try TempDir()
        let dir = try home.mkdir("code/site/.next")
        #expect(PathSafety(home: home.url).check(dir) == .ok)
    }

    @Test func outsideHomeIsRefused() throws {
        let home = try TempDir()
        #expect(PathSafety(home: home.url).check(URL(fileURLWithPath: "/etc")) != .ok)
    }

    @Test func dotDotEscapeIsRefused() throws {
        let home = try TempDir()
        let escape = home.url.appendingPathComponent("code/../../etc")
        #expect(PathSafety(home: home.url).check(escape) != .ok)
    }

    @Test func symlinkedFoundDirIsSkipped() throws {
        let home = try TempDir()
        let outside = try TempDir()
        try home.mkdir("code/site")
        let link = home.path("code/site/.next")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.url)

        let verdict = PathSafety(home: home.url).check(link)
        guard case .refused(let reason) = verdict else {
            Issue.record("expected refusal, got \(verdict)")
            return
        }
        #expect(reason.contains("symlink"))
    }

    @Test func symlinkedAncestorIsRefused() throws {
        let home = try TempDir()
        let outside = try TempDir()
        try FileManager.default.createDirectory(at: outside.path("site/.next"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.path("code"), withDestinationURL: outside.url)
        #expect(PathSafety(home: home.url).check(home.path("code/site/.next")) != .ok)
    }

    @Test func protectedPathsAreRefused() throws {
        let home = try TempDir()
        let safety = PathSafety(home: home.url)
        for relative in PathSafety.protectedRelativePaths {
            #expect(safety.check(home.path(relative)) != .ok, "\(relative) must be refused")
            #expect(safety.check(home.path(relative + "/child")) != .ok, "\(relative)/child must be refused")
        }
        #expect(safety.check(home.url) != .ok, "the home folder itself must be refused")
    }

    @Test func protectedPathsAreRefusedCaseInsensitively() throws {
        let home = try TempDir()
        let safety = PathSafety(home: home.url)
        #expect(safety.check(home.path("library/keychains/login.keychain-db")) != .ok)
        #expect(safety.check(home.path(".SSH/id_ed25519")) != .ok)
        #expect(safety.check(home.path("LIBRARY/Mobile Documents")) != .ok)
    }

    @Test func theUserFolderIsAllowedOnlyWhenGivenAndOnlyTwoLevelsDown() throws {
        let home = try TempDir()
        let folders = try home.mkdir("var-folders/ab/xyz")
        try home.write("var-folders/ab/xyz/X/com.google.Chrome.code_sign_clone/clone.1/a", "a")
        let clone = folders.appendingPathComponent("X/com.google.Chrome.code_sign_clone")
        let safety = PathSafety(home: home.path("home"), userFolders: folders)

        #expect(safety.check(clone) == .ok)
        #expect(safety.check(clone.appendingPathComponent("clone.1")) == .ok)
        #expect(safety.check(folders.appendingPathComponent("X")) != .ok, "C, T and X themselves stay")
        #expect(safety.check(folders) != .ok)
        #expect(PathSafety(home: home.path("home")).check(clone) != .ok, "without the user folder, it is outside the home")
        try FileManager.default.createSymbolicLink(at: folders.appendingPathComponent("T"), withDestinationURL: home.path("home"))
        #expect(safety.check(folders.appendingPathComponent("T/anything")) != .ok, "never through a symlink")
    }

    @Test func onlyItemsInICloudDrivesTrashAreAllowed() throws {
        let home = try TempDir()
        let safety = PathSafety(home: home.url)
        #expect(safety.check(home.path("Library/Mobile Documents/.Trash/old.pages")) == .ok)
        #expect(safety.check(home.path("Library/Mobile Documents/.Trash")) != .ok, "the Trash folder itself stays")
        #expect(safety.check(home.path("Library/Mobile Documents/com~apple~CloudDocs/.Trash/x")) != .ok)
        #expect(safety.check(home.path("Library/Mobile Documents/com~apple~CloudDocs/report.pages")) != .ok)
        #expect(safety.check(home.path("Library/Mobile Documents/.Trash/../com~apple~CloudDocs")) != .ok)
    }

    @Test func iCloudDriveIsAPlaceShownForSizeButNothingInItIs() throws {
        let home = try TempDir()
        try home.mkdir("Library/Mobile Documents/com~apple~CloudDocs")
        let safety = PathSafety(home: home.url)
        #expect(safety.checkSizeOnly(home.path("Library/Mobile Documents")) == .ok)
        #expect(safety.checkSizeOnly(home.path("Library/Mobile Documents/com~apple~CloudDocs")) != .ok)
        #expect(safety.check(home.path("Library/Mobile Documents")) != .ok, "never removed")
    }

    @Test func protectedPrefixDoesNotOverMatch() throws {
        let home = try TempDir()
        let dir = try home.mkdir("Library/MailCache")
        #expect(PathSafety(home: home.url).check(dir) == .ok)
    }

    @Test func pathWithSpacesAndUnicodeIsOk() throws {
        let home = try TempDir()
        let dir = try home.mkdir("code/Mon Projet ü/.next")
        #expect(PathSafety(home: home.url).check(dir) == .ok)
    }

    @Test func ownSupportFolderIsRefused() throws {
        let home = try TempDir()
        let lock = try home.write("Library/Application Support/GiveMySpaceBack/operation.lock")
        #expect(PathSafety(home: home.url).check(lock) != .ok)
        #expect(PathSafety(home: home.url).check(lock.deletingLastPathComponent()) != .ok)
    }
}

@Suite struct SizerMeasureTests {
    @Test func aFolderItCannotOpenMakesTheSizeIncomplete() throws {
        let dir = try TempDir()
        try dir.write("tree/readable.bin", String(repeating: "x", count: 10_000))
        let closed = try dir.mkdir("tree/closed")
        try dir.write("tree/closed/secret.bin", String(repeating: "y", count: 10_000))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

        let measured = Sizer.measure(dir.path("tree"))

        #expect(!measured.complete)
        #expect(measured.bytes > 0)
        #expect(Sizer.measure(dir.path("tree/readable.bin")).complete)
    }
}

@Suite struct SizerDeadlineTests {
    @Test func aWalkPastItsTimeStopsWithWhatItHasAndSaysSo() throws {
        let dir = try TempDir()
        for index in 0..<5000 { try dir.write("tree/\(index / 100)/\(index).bin", "x") }

        let late = Sizer.measure(dir.path("tree"), until: Date.distantPast) { _ in false }
        let whole = Sizer.measure(dir.path("tree"), until: .distantFuture) { _ in false }

        #expect(late.timedOut && !late.complete)
        #expect(late.bytes < whole.bytes)
        #expect(!whole.timedOut && whole.complete)
    }
}

@Suite struct SizerStopTests {
    @Test func aStoppedWalkEndsWithWhatItHasAndSaysThereIsMore() throws {
        let dir = try TempDir()
        for index in 0..<5000 { try dir.write("tree/\(index / 100)/\(index).bin", "x") }
        let signal = StopSignal()
        signal.stop()

        let stopped = Sizer.measure(dir.path("tree"), until: .distantFuture, stop: signal) { _ in false }

        #expect(stopped.timedOut && !stopped.complete)
        #expect(!Sizer.measure(dir.path("tree"), until: .distantFuture, stop: StopSignal()) { _ in false }.timedOut)
    }
}

@Suite struct InstalledAppsTrashTests {
    @Test func aCopyParkedInTheTrashIsNotInstalled() {
        let dump = """
            path:          /Applications/GarageBand.app (0x1a2)
            identifier:    com.apple.garageband10
            ----
            path:          /Users/me/.Trash/Logic Pro.app (0x1a3)
            identifier:    com.apple.logic10
            ----
            path:          /Volumes/Disk/.Trashes/501/MainStage.app (0x1a4)
            identifier:    com.apple.mainstage3
            ----
            path:          /Volumes/Disk/Apps/.Trash/Final Cut Pro.app (0x1a5)
            identifier:    com.apple.FinalCut
            """
        let ids = InstalledApps.bundleIDs(inDump: dump, home: "/Users/me") { _ in true }
        #expect(ids == ["com.apple.garageband10", "com.apple.finalcut"], "a nested .Trash folder can hold a real install")
    }

    @Test func aParallelsShortcutToAWindowsProgramIsNotAMacApp() {
        let dump = """
            path:          /Users/me/Applications (Parallels)/{0a1b}Applications.localized/Notepad.app (0x2b1)
            identifier:    com.parallels.winapp.0a1b.notepad
            ----
            path:          /Applications/Parallels Desktop.app (0x2b2)
            identifier:    com.parallels.desktop.console
            """
        let ids = InstalledApps.bundleIDs(inDump: dump, home: "/Users/me") { _ in true }
        #expect(ids == ["com.parallels.desktop.console"])
    }
}
