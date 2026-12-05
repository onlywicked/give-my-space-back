public import SwiftUI

/// A capsule for thin outlines. `Capsule().strokeBorder` at half a point draws a stray straight edge beside each round end,
/// so outlines use this rounded rectangle with half-height corners, which looks the same.
public struct Pill: InsettableShape {
    private var inset: CGFloat = 0

    public init() {}

    public func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: inset)
        return RoundedRectangle(cornerRadius: min(rect.width, rect.height) / 2, style: .circular).path(in: rect)
    }

    public func inset(by amount: CGFloat) -> Self {
        var pill = self
        pill.inset += amount
        return pill
    }
}
