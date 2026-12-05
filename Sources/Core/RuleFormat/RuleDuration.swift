public import Foundation

/// A rule duration such as `12h`, `7d` or `4w`.
public struct RuleDuration: Equatable, Sendable {
    public let seconds: TimeInterval

    public init(seconds: TimeInterval) {
        self.seconds = seconds
    }

    public struct ParseError: Error, Equatable {
        public let text: String
    }

    public init(parsing text: String) throws {
        guard let unit = text.last, let amount = Int(text.dropLast()), amount >= 0 else {
            throw ParseError(text: text)
        }
        switch unit {
        case "h": seconds = TimeInterval(amount) * 3_600
        case "d": seconds = TimeInterval(amount) * 86_400
        case "w": seconds = TimeInterval(amount) * 604_800
        default: throw ParseError(text: text)
        }
    }
}

extension RuleDuration {
    /// In words for a sentence: "day", "60 days", "hour", "3 hours".
    public var spoken: String {
        let days = Int(seconds / 86_400)
        if days >= 1 { return days == 1 ? "day" : "\(days) days" }
        let hours = max(1, Int(seconds / 3_600))
        return hours == 1 ? "hour" : "\(hours) hours"
    }
}
