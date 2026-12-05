import Foundation
public import Platform
public import RuleFormat

public enum ScanEvent: Sendable {
    case ruleStarted(String)
    case finding(Finding)
    case ruleFinished(String, bytes: Int64)
    case warning(String)
}

/// Runs rules (four at a time) and streams what each one finds.
public struct Scanner: Sendable {
    public let rules: [LoadedRule]
    public let matcher: Matcher
    public let state: any SystemState
    public let protected: ProtectedItems

    public init(rules: [LoadedRule], matcher: Matcher, state: any SystemState, protected: ProtectedItems? = nil) {
        self.rules = rules
        self.matcher = matcher
        self.state = state
        self.protected = protected ?? .none(home: matcher.home)
    }

    /// Ending the stream, by leaving it or by cancelling the task reading it, stops `stop`: no rule starts after that, and
    /// the folders being measured stop being walked.
    public func run(stop: StopSignal = StopSignal()) -> AsyncStream<ScanEvent> {
        let rules = rules
        let matcher = matcher
        let state = state
        let protected = protected
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: [ScanEvent].self) { group in
                    var pending = rules[...]
                    func startNext() {
                        guard let rule = pending.popFirst() else { return }
                        continuation.yield(.ruleStarted(rule.rule.id))
                        group.addTask { Self.scan(rule, matcher: matcher, state: state, protected: protected, stop: stop) }
                    }
                    for _ in 0..<4 { startNext() }
                    for await events in group {
                        for event in events { continuation.yield(event) }
                        if Task.isCancelled || stop.isStopped { break }
                        startNext()
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { termination in
                task.cancel()
                if case .cancelled = termination { stop.stop() }
            }
        }
    }

    public func runToEnd() async -> [Finding] {
        var findings: [Finding] = []
        for await event in run() {
            if case .finding(let finding) = event { findings.append(finding) }
        }
        return findings.sorted { $0.bytes > $1.bytes }
    }

    /// One rule's events after its start event: warnings, findings, then the finish event. Stopped while it measures, it
    /// reports nothing, so a size cut short is never offered.
    package static func scan(
        _ loaded: LoadedRule, matcher: Matcher, state: any SystemState, protected: ProtectedItems? = nil, stop: StopSignal? = nil
    ) -> [ScanEvent] {
        let protected = protected ?? .none(home: matcher.home)
        let (candidates, warnings) = matcher.candidates(
            for: loaded.rule.find, modifiers: loaded.rule.modifiers, now: state.now(), installed: state.installedBundleIDs)
        var events = warnings.map(ScanEvent.warning)
        var total: Int64 = 0
        // Size candidates in parallel: one walk per folder, the disk is the bottleneck.
        // Identities before sizes: the finding then describes the item that was measured, never one swapped in after.
        let identities = candidates.map { FileIdentity(of: $0.url) }
        let sizes = SizeBox(count: candidates.count)
        DispatchQueue.concurrentPerform(iterations: candidates.count) { index in
            let skip = { (folder: URL) in !matcher.access.mayMeasure(folder) }
            sizes.set(index, Sizer.measure(candidates[index].url, until: .distantFuture, stop: stop, skip: skip).bytes)
        }
        if stop?.isStopped == true { return [] }
        for (index, candidate) in candidates.enumerated() {
            let bytes = sizes.get(index)
            guard bytes > 0 else { continue }
            let finding = Finding(
                ruleID: loaded.rule.id,
                source: loaded.source.label,
                path: candidate.url.path,
                bytes: bytes,
                safety: loaded.rule.safety,
                keptReason: protected.protects(path: candidate.url.path, ruleID: loaded.rule.id)
                    ? .protected
                    // A guard's reason first: what a guard keeps is not offered, even for size.
                    : Guards.keepReason(for: candidate, guards: loaded.rule.keepIf, state: state, home: matcher.home)
                        ?? (loaded.rule.safety == .manual ? .manual : nil),
                identity: identities[index]
            )
            if finding.keptReason == nil { total += finding.bytes }
            events.append(.finding(finding))
        }
        events.append(.ruleFinished(loaded.rule.id, bytes: total))
        return events
    }
}

/// Thread-safe slots for sizes written from `concurrentPerform`.
private final class SizeBox: @unchecked Sendable {
    private var values: [Int64]
    private let lock = NSLock()
    init(count: Int) { values = Array(repeating: 0, count: count) }
    func set(_ index: Int, _ value: Int64) { lock.withLock { values[index] = value } }
    func get(_ index: Int) -> Int64 { lock.withLock { values[index] } }
}
