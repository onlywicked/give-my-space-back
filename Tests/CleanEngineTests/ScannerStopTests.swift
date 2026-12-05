import Foundation
import Platform
import RuleFormat
import TestSupport
import Testing

@testable import CleanEngine

/// A scan that is cancelled stops its work: no rule starts after it, and the folders being measured stop being walked.
@Suite struct ScannerStopTests {
    @Test func aStoppedRuleReportsNothingRatherThanAPartOfItsSize() throws {
        let world = try World()
        for index in 0..<5_000 { try world.home.write(".bun/install/cache/many/\(index).js", "x") }
        let rule = try #require(world.rules.first { $0.rule.id == "caches.bun.install-cache" })
        let stopped = StopSignal()
        stopped.stop()

        let events = Scanner.scan(rule, matcher: world.matcher, state: world.state(), stop: stopped)

        #expect(!events.contains { if case .finding = $0 { true } else { false } }, "a size cut short is never offered")
        let whole = Scanner.scan(rule, matcher: world.matcher, state: world.state(), stop: StopSignal())
        #expect(whole.contains { if case .finding = $0 { true } else { false } }, "the same rule, not stopped, finds it")
    }

    @Test func endingTheScanStopsTheWalksAlreadyRunning() async throws {
        let world = try World()
        let stop = StopSignal()
        let scanner = Scanner(rules: world.rules, matcher: world.matcher, state: world.state())
        let consumer = Task { for await _ in scanner.run(stop: stop) {} }
        consumer.cancel()
        await consumer.value
        #expect(stop.isStopped)
    }

    @Test func noRuleStartsAfterTheScanEnds() async throws {
        let world = try World()
        let started = LockedArray<Date>([])
        let state = CountingState(base: world.state(), started: started)
        let rules = Array(repeating: world.rules, count: 20).flatMap { $0 }
        let scanner = Scanner(rules: rules, matcher: world.matcher, state: state)
        for await event in scanner.run() {
            if case .ruleFinished = event { break }
        }
        // Gives a scan that kept going after it ended the time to start the rest of its rules.
        try await Task.sleep(for: .milliseconds(300))
        #expect(started.values.count <= 8, "\(started.values.count) of \(rules.count) rules ran after the scan ended")
    }
}

/// The world's state, noting each time a rule asks for the time, which every rule does once as it starts.
private struct CountingState: SystemState {
    let base: any SystemState
    let started: LockedArray<Date>
    func processWorkingDirectories() -> [URL] { base.processWorkingDirectories() }
    func processPaths() -> [URL] { base.processPaths() }
    func runningBundleIDs() -> Set<String> { base.runningBundleIDs() }
    func installedBundleIDs() -> Set<String> { base.installedBundleIDs() }
    func now() -> Date {
        let date = base.now()
        started.append(date)
        return date
    }
}
