import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

@Suite struct ReferenceCheckTests {
    @Test func namesWithPatternCharactersOnlyMatchThemselves() throws {
        let home = try TempDir()
        try home.write(".example/settings", "use = v[1]*\n")
        try home.write(".example/items/v1x/a", "a")
        try home.write(".example/items/v[1]*/a", "a")
        let matcher = Matcher(
            home: home.url, projectRoots: [], safety: PathSafety(home: home.url), access: DiskAccess(home: home.url, fullDiskAccess: true))
        let spec = References(
            sources: [References.Source(files: ["~/.example/settings"], projectFiles: [], pattern: "^use = (.+)$", required: true)],
            matches: ["{ref}"], againstPath: false)
        let check = ReferenceCheck(spec, matcher: matcher)

        #expect(check.isUnreferenced(home.path(".example/items/v1x")), "a name like v[1]* is not a pattern")
        #expect(!check.isUnreferenced(home.path(".example/items/v[1]*")))
    }

    @Test func aRequiredSourceThatGivesNoNameFindsNothing() throws {
        let home = try TempDir()
        try home.write(".example/items/old/a", "a")
        let matcher = Matcher(
            home: home.url, projectRoots: [], safety: PathSafety(home: home.url), access: DiskAccess(home: home.url, fullDiskAccess: true))
        let spec = References(
            sources: [References.Source(files: ["~/.example/settings"], projectFiles: [], pattern: "^use = (.+)$", required: true)],
            matches: ["{ref}"], againstPath: false)
        #expect(!ReferenceCheck(spec, matcher: matcher).isUnreferenced(home.path(".example/items/old")))
    }
}
