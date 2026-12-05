public import Observation

/// The startup disk's free space for the menu bar, read once a minute. It changes only when the shown size changes,
/// so the menu bar item redraws about as often as its text does.
@MainActor @Observable
public final class FreeSpace {
    public private(set) var disk: DiskSpace
    @ObservationIgnored private let read: @MainActor () -> DiskSpace
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(read: @escaping @MainActor () -> DiskSpace = { DiskSpace.current() }) {
        self.read = read
        self.disk = read()
    }

    public var text: String { Format.bytes(disk.free) }

    public func refresh() {
        let now = read()
        if Format.bytes(now.free) != text || Format.bytes(now.total) != Format.bytes(disk.total) { disk = now }
    }

    public func start() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.refresh()
            }
        }
    }
}
