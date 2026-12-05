import Foundation
import Platform
import TestSupport
import Testing

@testable import CleanEngine

@Suite(.serialized) struct ProtectedItemsTests {
    @Test func pathProtectsItsSubtreeOnly() throws {
        let home = try TempDir()
        let items = ProtectedItems(entries: [.path("~/code/app")], home: home.url)
        #expect(items.protects(path: home.path("code/app").path, ruleID: "x"))
        #expect(items.protects(path: home.path("code/app/node_modules").path, ruleID: "x"))
        #expect(!items.protects(path: home.path("code/apple/node_modules").path, ruleID: "x"))
    }

    @Test func nameMatchesLastComponentOnly() throws {
        let home = try TempDir()
        let items = ProtectedItems(entries: [.name("node_modules")], home: home.url)
        #expect(items.protects(path: home.path("code/shop/node_modules").path, ruleID: "x"))
        #expect(!items.protects(path: home.path("code/node_modules_old").path, ruleID: "x"))
    }

    @Test func savedListLoadsBack() throws {
        let home = try TempDir()
        let file = home.path("support/protected.json")
        let items = ProtectedItems(
            entries: [.path("~/code/archive"), .name("node_modules"), .rule("dev.nextjs.build-output")], home: home.url)
        try items.save(to: file)
        #expect(try ProtectedItems.load(from: file, home: home.url) == items)
        #expect(try ProtectedItems.load(from: home.path("missing.json"), home: home.url).entries.isEmpty)
    }

    @Test func invalidFileThrowsNamingIt() throws {
        let home = try TempDir()
        let file = try home.write("protected.json", "{")
        #expect {
            try ProtectedItems.load(from: file, home: home.url)
        } throws: { error in
            "\(error)".contains(file.path)
        }
    }

    @Test func ruleEntryKeepsEveryFindingOfThatRule() async throws {
        let world = try World()
        let protected = ProtectedItems(entries: [.rule("dev.nextjs.build-output")], home: world.home.url)

        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state(busy: false), protected: protected)
            .runToEnd()

        let next = findings.filter { $0.ruleID == "dev.nextjs.build-output" }
        #expect(!next.isEmpty)
        #expect(next.allSatisfy { $0.keptReason == .protected })
        #expect(findings.contains { $0.ruleID != "dev.nextjs.build-output" && $0.keptReason == nil })
    }

    @Test func removerRechecksProtection() async throws {
        let world = try World()
        let findings = await Scanner(rules: world.rules, matcher: world.matcher, state: world.state(busy: false)).runToEnd()
        let idle = try #require(findings.first { $0.path.hasSuffix("code/idle/.next") })
        let protectedNow = ProtectedItems(entries: [.path("~/code/idle")], home: world.home.url)
        let remover = Remover(
            rules: world.rules, matcher: world.matcher, state: world.state(busy: false), safety: PathSafety(home: world.home.url),
            trash: .folder(world.home.path(".test-trash")), protected: protectedNow)

        let outcome = try #require(remover.remove([idle], mode: .trash, dryRun: false).first)

        #expect(outcome.status == .skipped)
        #expect(outcome.reason == KeepReason.protected.rawValue)
        #expect(FileManager.default.fileExists(atPath: idle.path))
    }

    @Test func aFolderHoldingAProtectedItemIsProtected() throws {
        let home = try TempDir()
        let items = ProtectedItems(entries: [.path("~/code/shop/.next/keep.json")], home: home.url)
        #expect(items.protects(path: home.path("code/shop/.next").path, ruleID: "x"), "removing .next would take keep.json")
        #expect(!items.protects(path: home.path("code/other/.next").path, ruleID: "x"))
    }

    @Test func pathsMatchWithoutRegardToCase() throws {
        let home = try TempDir()
        let items = ProtectedItems(entries: [.path("~/Code/Shop")], home: home.url)
        #expect(items.protects(path: home.path("code/shop/node_modules").path, ruleID: "x"))
    }

    @Test func aListBehindAClosedFolderStopsTheScan() throws {
        let home = try TempDir()
        let closed = try home.mkdir("support")
        try home.write("support/protected.json", #"{"entries":[]}"#)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }

        #expect(throws: (any Error).self) { try ProtectedItems.load(from: closed.appendingPathComponent("protected.json"), home: home.url) }
    }

    @Test func aDanglingLinkAsTheListStopsTheScan() throws {
        let home = try TempDir()
        let link = home.path("protected.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home.path("gone.json"))

        #expect(throws: (any Error).self) { try ProtectedItems.load(from: link, home: home.url) }
    }
}
