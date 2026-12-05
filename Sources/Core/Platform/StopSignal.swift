import os

/// Tells a long walk on another thread to end early, with what it has so far.
public final class StopSignal: Sendable {
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    public init() {}

    public func stop() { stopped.withLock { $0 = true } }
    public var isStopped: Bool { stopped.withLock { $0 } }
}
