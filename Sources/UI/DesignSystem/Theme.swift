public import AppKit
public import SwiftUI
import os

/// System colors with names that say what they are for. Everything follows the Mac's appearance and accent color.
public enum Palette {
    public static let secondaryText = Color(nsColor: .secondaryLabelColor)
    public static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
    /// The fill behind grouped content, like a list's rounded background.
    public static let card = Color(nsColor: .quaternarySystemFill)
    public static let cardStroke = Color(nsColor: .separatorColor)
    public static let safe = adaptive(dark: (0.19, 0.82, 0.35), light: (0.1, 0.56, 0.22))
    public static let checkFirst = adaptive(dark: (1, 0.702, 0.251), light: (0.78, 0.42, 0))
    /// Items a tool manages itself, shown for their size only.
    public static let manual = adaptive(dark: (0.49, 0.72, 1), light: (0.1, 0.4, 0.82))
    public static let warning = adaptive(dark: (1, 0.702, 0.251), light: (0.78, 0.42, 0))

    /// One color per appearance: the bright tones read on the dark window, the deeper ones on the light one.
    public static func adaptive(dark: (Double, Double, Double), light: (Double, Double, Double)) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let (red, green, blue) = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
            })
    }
    /// The empty part of a storage bar: free space.
    public static let storageTrack = Color.primary.opacity(0.09)
    public static let link = Color(nsColor: .linkColor)
}

public enum Format {
    /// A size the way Finder counts it (1 GB is 1,000,000,000 bytes), with three digits at most: 492 GB, 21.4 GB, 4.6 GB.
    public static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "Zero KB" }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var amount = max(Double(value), 1_000) / 1_000
        var unit = 0
        while unit < units.count - 1, rounded(amount) >= 1_000 {
            amount /= 1_000
            unit += 1
        }
        return "\(rounded(amount).formatted(.number.precision(.fractionLength(0...2)))) \(units[unit])"
    }

    /// Rounded to three significant digits, never fewer than the whole part: 491.54 to 492, 21.43 to 21.4, 1.254 to 1.25.
    private static func rounded(_ amount: Double) -> Double {
        let decimals = amount >= 100 ? 0 : amount >= 10 ? 1 : 2
        let scale = pow(10, Double(decimals))
        return (amount * scale).rounded() / scale
    }

    public static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

/// Free and total space of the startup disk.
public struct DiskSpace: Equatable, Sendable {
    public let free: Int64
    public let total: Int64

    /// The startup disk's space, read again when the last reading is older than `maxAge`. Reading the purgeable share
    /// asks every app's cache extension, Apple Music's among them, how much it could free, so it is not done on every
    /// redraw; pass 0 right after space was freed.
    public static func current(maxAge: TimeInterval = 30) -> Self { current(maxAge: maxAge, now: Date(), read: readLive) }

    static func current(maxAge: TimeInterval, now: Date, read: () -> Self) -> Self {
        if let last = lastReading.withLock({ $0 }), now.timeIntervalSince(last.at) < maxAge { return last.space }
        let space = read()
        lastReading.withLock { $0 = (now, space) }
        return space
    }

    private static let lastReading = OSAllocatedUnfairLock<(at: Date, space: Self)?>(initialState: nil)

    static func readLive() -> Self {
        let url = URL(fileURLWithPath: "/")
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        ])
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let plain = Int64(values?.volumeAvailableCapacity ?? 0)
        return Self(free: important, total: Int64(values?.volumeTotalCapacity ?? 0), purgeable: max(0, important - plain))
    }

    /// Space macOS frees on its own when it runs low, counted as free.
    public var purgeable: Int64 = 0

    public init(free: Int64, total: Int64, purgeable: Int64 = 0) {
        self.free = free
        self.total = total
        self.purgeable = purgeable
    }

    public var used: Int64 { total - free }
}
