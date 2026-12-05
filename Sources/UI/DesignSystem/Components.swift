public import AppKit
public import RuleFormat
public import SwiftUI

/// "Safe", "Review" or "Manual", in green, orange and blue.
public struct SafetyLabel: View {
    let safety: Safety

    public init(safety: Safety) { self.safety = safety }

    public var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .accessibilityLabel(spoken)
    }

    private var title: String {
        switch safety {
        case .safe: "Safe"
        case .checkFirst: "Review"
        case .manual: "Manual"
        }
    }

    private var color: Color {
        switch safety {
        case .safe: Palette.safe
        case .checkFirst: Palette.checkFirst
        case .manual: Palette.manual
        }
    }

    private var spoken: String {
        switch safety {
        case .safe: "Safe to remove"
        case .checkFirst: "Check before removing"
        case .manual: "Shown for size only, manage it in its own app"
        }
    }
}

/// The bar along the bottom of a screen: a summary on the left, actions on the right.
public struct BottomBar<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing

    public init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 16) {
            leading.font(.system(size: 13))
            Spacer(minLength: 12)
            trailing
        }
        .padding(.leading, 28)
        .padding(.trailing, 20)
        .frame(height: 76)
        .background(BarColor.fill)
        .overlay(alignment: .top) { Rectangle().fill(BarColor.line).frame(height: 0.5) }
    }
}

/// Rounded grouped content, like the inset lists in System Settings.
public struct GroupedSection<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.cardStroke.opacity(0.6), lineWidth: 0.5))
    }
}

/// Tracks whether the Option key is down, for "Delete Immediately".
@MainActor @Observable
public final class ModifierKeys {
    public private(set) var option = false
    private var monitor: Any?

    public init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.option = event.modifierFlags.contains(.option)
            return event
        }
    }
}

public func revealInFinder(_ paths: [String]) {
    NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
}

/// "~/code/app/.next" style display path.
public func displayPath(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}

extension View {
    /// The frame every tab's content uses. An explicit ideal height keeps a long scrolling list from becoming the
    /// window's size, so the content stays inside the window instead of spilling above the toolbar.
    public func tabContent() -> some View {
        frame(minWidth: 600, idealWidth: 900, maxWidth: .infinity, minHeight: 400, idealHeight: 600, maxHeight: .infinity)
    }
}

/// The boards' search field: a 30 pt glass capsule. Escape or the clear button empties it.
public struct SearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool

    public init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        self._text = text
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.7))
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.primary.opacity(0.7)))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.7))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Pill().fill(Color.primary.opacity(0.07)))
        .overlay(Pill().strokeBorder(Color.primary.opacity(focused ? 0.3 : 0.12), lineWidth: 0.5))
        .contentShape(Pill())
        .onTapGesture { focused = true }
    }
}

/// A thin progress bar with a gradient fill, as on the scanning and checking boards.
public struct ProgressLine: View {
    let fraction: Double
    let colors: [Color]

    public init(fraction: Double, colors: [Color] = [Color(red: 0.35, green: 0.64, blue: 1), Color(red: 0.61, green: 0.48, blue: 1)]) {
        self.fraction = fraction
        self.colors = colors
    }

    public var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                .animation(.smooth, value: fraction)
        }
        .frame(height: 6)
        .background(Capsule().fill(Color.primary.opacity(0.1)))
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
    }
}

/// The bottom bar: a dark band on the dark window, a light frosted one on the light window.
enum BarColor {
    static let fill = Color(
        nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.2) : NSColor(white: 1, alpha: 0.6)
        })
    static let line = Color(
        nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.1)
        })
}
