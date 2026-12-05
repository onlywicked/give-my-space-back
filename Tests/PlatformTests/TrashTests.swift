import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct TrashTests {
    @Test func folderTrashMovesItemsAndKeepsSameNamesApart() throws {
        let dir = try TempDir()
        let bin = try dir.mkdir("bin")
        let first = try dir.write("a/node_modules/x")
        let second = try dir.write("b/node_modules/y")
        let trash = Trash.folder(bin)

        let one = try trash.move(first.deletingLastPathComponent())
        let two = try trash.move(second.deletingLastPathComponent())

        #expect(one != two)
        #expect(one.lastPathComponent == "node_modules" && two.lastPathComponent == "node_modules")
        #expect(one.path.hasPrefix(bin.path) && two.path.hasPrefix(bin.path))
        #expect(FileManager.default.fileExists(atPath: one.appendingPathComponent("x").path))
        #expect(!FileManager.default.fileExists(atPath: dir.path("a/node_modules").path))
    }
}
