public import RuleFormat
public import SwiftUI

extension RuleCategory {
    /// The symbol on the tile of an item or rule in this section.
    public var tileSymbol: String {
        switch self {
        case .developer: "hammer.fill"
        case .appCaches: "shippingbox.fill"
        case .browsers: "globe"
        case .communication: "bubble.left.and.bubble.right.fill"
        case .design: "paintbrush.pointed.fill"
        case .logs: "doc.text.fill"
        case .installers: "arrow.down.circle.fill"
        case .leftovers: "app.dashed"
        case .system: "gearshape.fill"
        case .trash: "trash.fill"
        case .aiTools: "sparkle"
        }
    }

    /// The tile color, matching what this section counts toward on the storage bar.
    public var tileColor: Color {
        switch self {
        case .developer: Color(red: 0.353, green: 0.635, blue: 1)
        case .appCaches, .browsers, .communication, .design, .logs: Color(red: 0.608, green: 0.482, blue: 1)
        case .aiTools: Color(red: 1, green: 0.561, blue: 0.784)
        case .leftovers: Color(red: 0.247, green: 0.816, blue: 0.788)
        case .installers, .trash: Color(red: 1, green: 0.702, blue: 0.251)
        case .system: Color(white: 0.5)
        }
    }
}
