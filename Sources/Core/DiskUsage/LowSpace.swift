/// When the startup disk counts as low on space, and when to say so.
public enum LowSpace {
    /// Space comes back when free space rises this far above the line, so hovering around it warns only once.
    static let margin: Int64 = 5_000_000_000

    /// The line: 10% of the disk or 30 GB, whichever is smaller.
    public static func line(total: Int64) -> Int64 { min(total / 10, 30_000_000_000) }

    public static func isLow(free: Int64, total: Int64) -> Bool { free < line(total: total) }

    /// Remembers whether the person was already warned, so each drop below the line warns once.
    public struct Watch: Sendable {
        private var warned = false

        public init() {}

        public mutating func shouldWarn(free: Int64, total: Int64) -> Bool {
            if free >= line(total: total) + margin { warned = false }
            guard isLow(free: free, total: total), !warned else { return false }
            warned = true
            return true
        }
    }
}
