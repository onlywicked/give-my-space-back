import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct OperationLockTests {
    @Test func secondHolderIsTurnedAway() throws {
        let dir = try TempDir()
        let lock = OperationLock(url: dir.path("operation.lock"))

        let outer = lock.run("Clean") { lock.run("Apps") { 1 } }

        guard case .done(let inner) = outer, case .busy(let holder) = inner else {
            Issue.record("expected the nested run to be busy, got \(outer)")
            return
        }
        #expect(holder == "Clean")
    }

    @Test func lockIsFreeAfterTheBodyThrows() throws {
        let dir = try TempDir()
        let lock = OperationLock(url: dir.path("operation.lock"))
        struct Failure: Error {}

        #expect(throws: Failure.self) { _ = try lock.run("Clean") { throw Failure() } }

        guard case .done(let value) = lock.run("Apps", { 2 }) else {
            Issue.record("the lock stayed held after the body threw")
            return
        }
        #expect(value == 2)
    }

    @Test func missingFolderIsCreated() throws {
        let dir = try TempDir()
        let lock = OperationLock(url: dir.path("nested/support/operation.lock"))
        guard case .done(let value) = lock.run("Clean", { 3 }) else {
            Issue.record("could not take the lock")
            return
        }
        #expect(value == 3)
    }

    @Test func aLockPathThatIsALinkIsNeverFollowed() throws {
        let dir = try TempDir()
        let precious = try dir.write("precious.txt", "keep me")
        let link = dir.path("operation.lock")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: precious)

        let result = OperationLock(url: link).run("Clean") { 1 }

        guard case .busy = result else {
            Issue.record("took a lock through a symlink")
            return
        }
        #expect(try String(contentsOf: precious, encoding: .utf8) == "keep me")
    }
}
