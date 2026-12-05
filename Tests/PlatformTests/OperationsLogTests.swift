import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct OperationsLogTests {
    @Test func linesAddUpToWhatWasRemovedAndWhen() throws {
        let home = try TempDir()
        let log = OperationsLog(home: home.url)
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        log.append([.init(area: "Clean", action: "deleted", bytes: 1_000, path: "/u/a\tb")], at: first)
        log.append([.init(area: "Apps", action: "trashed", bytes: 500, path: "/Applications/X.app")], at: first.addingTimeInterval(60))

        let totals = log.totals()

        #expect(totals.bytes == 1_500)
        #expect(totals.since == first)
        #expect(log.url.path.hasSuffix("Library/Logs/GiveMySpaceBack/operations.log"))
        let text = try String(contentsOf: log.url, encoding: .utf8)
        #expect(
            text.split(separator: "\n").count == 2 && text.contains("\tClean\tdeleted\t1000\t/u/a b"),
            "one line each, tabs kept out of paths")
    }

    @Test func noLogMeansNothingRemovedYet() throws {
        let totals = OperationsLog(home: try TempDir().url).totals()
        #expect(totals.bytes == 0 && totals.since == nil)
    }
}
