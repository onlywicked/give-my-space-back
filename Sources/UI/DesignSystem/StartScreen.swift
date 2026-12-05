public import SwiftUI

/// The first screen of a tab: the app icon, what the tab does, and the one button that starts it.
/// Nothing on the Mac is read until that button is pressed.
public struct StartScreen<Below: View>: View {
    let title: String
    let line: String
    let button: String
    let action: () -> Void
    /// A line under the button, like when the last measurement was.
    let below: Below

    public init(_ title: String, line: String, button: String, action: @escaping () -> Void, @ViewBuilder below: () -> Below) {
        self.title = title
        self.line = line
        self.button = button
        self.action = action
        self.below = below()
    }

    public var body: some View {
        VStack(spacing: 0) {
            AppIconImage(size: 112)
            Text(title).font(.system(size: 30, weight: .bold)).tracking(-0.6).padding(.top, 14)
            Text(line)
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.7))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 780)
                .padding(.top, 8)
            Button(button, action: action)
                .primaryActionStyle()
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)
                // Hangs under the button without making the screen taller, so the icon, title and button sit
                // where every other tab's start screen has them.
                .overlay(alignment: .bottom) {
                    below.fixedSize().alignmentGuide(.bottom) { $0[.top] - 14 }
                }
        }
        .centeredInTab()
    }
}

extension StartScreen where Below == EmptyView {
    public init(_ title: String, line: String, button: String, action: @escaping () -> Void) {
        self.init(title, line: line, button: button, action: action) { EmptyView() }
    }
}

extension View {
    /// Centered in the tab, 20 pt above the middle, as on the boards. Every start, empty and finished screen uses it,
    /// so switching tabs never makes the content jump.
    public func centeredInTab() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
    }
}
