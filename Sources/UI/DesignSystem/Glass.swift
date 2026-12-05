import AppKit
public import SwiftUI

/// The tint behind each tab's window, as on the design canvas's Glass v2 page: in dark mode a deep gradient that darkens
/// toward the bottom, in light mode a pale wash of the same hue.
public enum WindowTint: Sendable {
    case clean, apps, aiTools, optimize, diskMap, rules

    /// The dark gradient from top to bottom.
    private var dark: [UInt32] {
        switch self {
        case .clean: [0x26365F, 0x18203A, 0x11172A]
        case .apps: [0x17444D, 0x102C33, 0x0B1F24]
        case .aiTools: [0x35295E, 0x211A3D, 0x15112A]
        case .optimize: [0x3A3C42, 0x26272C, 0x1B1C20]
        case .diskMap: [0x45301F, 0x2A1E14, 0x1B140E]
        case .rules: [0x1D4433, 0x132C22, 0x0D1F18]
        }
    }

    /// The light-mode wash.
    private var light: UInt32 {
        switch self {
        case .clean: 0xEEF2FA
        case .apps: 0xEBF5F6
        case .aiTools: 0xF2EFFA
        case .optimize: 0xF2F2F4
        case .diskMap: 0xF8F1E8
        case .rules: 0xECF5F0
        }
    }

    public var background: LinearGradient {
        let light = light
        let stops = dark.map { dark in
            Color(
                nsColor: NSColor(name: nil) { appearance in
                    NSColor(rgb: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
                })
        }
        return LinearGradient(colors: stops, startPoint: .top, endPoint: .bottom)
    }
}

extension NSColor {
    fileprivate convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1)
    }
}

extension View {
    /// Fills the window behind the content, under the toolbar, with the tab's tint.
    public func windowTint(_ tint: WindowTint) -> some View {
        background(tint.background.ignoresSafeArea())
    }

    /// The one main action of a screen: the Glass boards' solid capsule, 44 pt tall (30 pt with `large: false`, for a
    /// main action inside a card). It looks the same whether or not the window is in front, as on the boards.
    public func primaryActionStyle(large: Bool = true) -> some View {
        buttonStyle(BoardButtonStyle(prominent: true, large: large))
    }

    /// Secondary actions: the boards' quiet capsule, 30 pt tall (44 pt beside a large main action).
    public func secondaryActionStyle(large: Bool = false) -> some View {
        buttonStyle(BoardButtonStyle(prominent: false, large: large))
    }
}

/// The two button looks every Glass board uses.
public struct BoardButtonStyle: ButtonStyle {
    let prominent: Bool
    let wantsLarge: Bool
    /// A full-width button in a dialog: 38 pt tall, as on the dialog boards.
    let fills: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var hovering = false

    init(prominent: Bool, large: Bool, fills: Bool = false) {
        self.prominent = prominent
        self.wantsLarge = large
        self.fills = fills
    }

    private var large: Bool { wantsLarge || controlSize == .large || controlSize == .extraLarge }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fills ? 13 : large ? 14 : 12, weight: .semibold))
            .lineLimit(1)
            // A label is never cut off, except in a full-width dialog button, which takes the width it is given.
            .fixedSize(horizontal: !fills, vertical: false)
            .foregroundStyle(prominent ? BoardColor.onProminent : Color.primary)
            .padding(.horizontal, large ? (prominent ? 24 : 20) : 14)
            .frame(height: fills ? 38 : large ? 44 : 30)
            .background(Capsule().fill(prominent ? BoardColor.prominent : Color.primary.opacity(0.12)))
            .overlay {
                if !prominent { Pill().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
            }
            .shadow(color: .black.opacity(prominent && large ? 0.3 : 0), radius: 9, y: 6)
            .contentShape(Capsule())
            .brightness(hovering && isEnabled ? 0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// The boards' checkbox: 15 pt, filled system blue when on. Like the buttons, it keeps its colour when the window is
/// not in front.
public struct BoardCheckboxStyle: ToggleStyle {
    let showsLabel: Bool

    /// With `showsLabel` false only the box is drawn; the label is still read out by VoiceOver.
    public init(showsLabel: Bool = true) { self.showsLabel = showsLabel }

    public func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, showsLabel: showsLabel)
    }

    /// Box and label as one click target. Only the box greys out when the toggle is disabled, so a task that cannot run
    /// stays readable, as on the boards.
    private struct Row: View {
        let configuration: Configuration
        let showsLabel: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            HStack(spacing: 12) {
                BoardCheckboxStyle.box(on: configuration.isOn).opacity(isEnabled ? 1 : 0.45)
                if showsLabel { configuration.label }
            }
            .contentShape(Rectangle())
            .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }
    }

    fileprivate static func box(on: Bool, mixed: Bool = false) -> some View {
        let filled = on || mixed
        return ZStack {
            RoundedRectangle(cornerRadius: 3.5)
                .fill(filled ? Color(red: 0.039, green: 0.518, blue: 1) : Color.primary.opacity(0.08))
            RoundedRectangle(cornerRadius: 3.5)
                .strokeBorder(filled ? Color.clear : Color.primary.opacity(0.3), lineWidth: 0.5)
            if mixed {
                Capsule().fill(.white).frame(width: 7, height: 2)
            } else if on {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
            }
        }
        .frame(width: 15, height: 15)
    }
}

/// The checkbox above a list that selects every row: empty, a dash when only some rows are on, or a check. Clicking it
/// selects everything, or nothing once everything is on.
public struct SelectAllBox<Label: View>: View {
    public enum State: Sendable { case none, some, all }

    let state: State
    let action: () -> Void
    let label: Label

    public init(state: State, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.state = state
        self.action = action
        self.label = label()
    }

    public var body: some View {
        HStack(spacing: 12) {
            BoardCheckboxStyle.box(on: state == .all, mixed: state == .some)
            label
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(state == .all ? "All selected" : state == .some ? "Some selected" : "None selected")
    }
}

/// A rounded square in a color with a white symbol, the icon the boards give each kind of item.
public struct SymbolTile: View {
    let symbol: String
    let color: Color
    let size: CGFloat

    public init(_ symbol: String, color: Color, size: CGFloat = 32) {
        self.symbol = symbol
        self.color = color
        self.size = size
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(color.gradient)
            .overlay {
                Image(systemName: symbol).font(.system(size: size * 0.47, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension ToggleStyle where Self == BoardCheckboxStyle {
    public static var boardCheckbox: BoardCheckboxStyle { BoardCheckboxStyle() }
    public static var boardCheckboxBoxOnly: BoardCheckboxStyle { BoardCheckboxStyle(showsLabel: false) }
}

enum BoardColor {
    /// White on the dark boards; near-black in light mode so the main action still stands out.
    static let prominent = Color(
        nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : NSColor(rgb: 0x111318) })
    static let onProminent = Color(
        nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgb: 0x111318) : .white })
}

extension View {
    /// The rounded surface that holds a list or a group of rows, as on the Glass boards.
    public func surfaceCard() -> some View {
        background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The window's tab switch: labels on one glass bar with a single selection pill that slides between them, and no
/// dividers. Command-1 and onward pick a tab.
public struct TabSwitch<Tab: Hashable & Identifiable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    @Namespace private var pill

    public init(_ tabs: [Tab], selection: Binding<Tab>, title: @escaping (Tab) -> String) {
        self.tabs = tabs
        self._selection = selection
        self.title = title
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                let selected = tab == selection
                Button {
                    withAnimation(.smooth(duration: 0.3)) { selection = tab }
                } label: {
                    Text(title(tab))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Color(red: 0.067, green: 0.075, blue: 0.094) : Color.primary.opacity(0.78))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background {
                            if selected {
                                Capsule().fill(Color.white).shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(min(index + 1, 9))")), modifiers: .command)
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(3)
    }
}

/// The app's own icon at a given size.
public struct AppIconImage: View {
    let size: CGFloat

    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Image(nsImage: Self.icon).resizable().frame(width: size, height: size).accessibilityHidden(true)
    }

    /// Read from the app's own icon file, once. `NSApplication.applicationIconImage` can still be a generic placeholder
    /// (a folder) in the first moments after launch, and a view that read it then would keep showing it. The Snapshots
    /// tool has no bundle, so it falls back to the icon it sets.
    @MainActor private static let icon: NSImage =
        Bundle.main.image(forResource: "AppIcon") ?? NSApplication.shared.applicationIconImage
}

extension View {
    /// A glass panel as on the boards: a dark tinted layer with a light top edge, over the system's Liquid Glass on
    /// macOS 26 (a material before it). The glass is only the background, so the content keeps its own colors, and the
    /// tint keeps text readable over anything behind the panel.
    public func glassSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background {
            ZStack {
                GlassBackdrop(shape: shape)
                shape.fill(GlassColor.tint)
                shape.fill(
                    LinearGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            }
        }
        .clipShape(shape)
    }
}

/// The blur under a glass panel: Liquid Glass on macOS 26, a material before it.
private struct GlassBackdrop: View {
    let shape: RoundedRectangle

    var body: some View {
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
        }
    }
}

enum GlassColor {
    /// The boards' panel tint: deep navy in dark mode, a pale wash in light mode.
    static let tint = Color(
        nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.12, green: 0.15, blue: 0.25, alpha: 0.82) : NSColor(white: 1, alpha: 0.78)
        })
    /// A dialog's own layer over its glass, so the screen behind does not show through its text.
    static let dialog = Color(
        nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.12, green: 0.15, blue: 0.25, alpha: 0.92) : NSColor(white: 1, alpha: 0.92)
        })
}

/// A small glass dialog over the window, as on the first-scan board: the app icon, a question, a line of why, and two
/// stacked buttons. The window behind dims, and Escape picks the second button.
public struct GlassDialog: View {
    let title: String
    let message: String
    let primary: (String, () -> Void)
    let secondary: (String, () -> Void)

    public init(title: String, message: String, primary: (String, () -> Void), secondary: (String, () -> Void)) {
        self.title = title
        self.message = message
        self.primary = primary
        self.secondary = secondary
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea().onTapGesture {}
            VStack(spacing: 0) {
                AppIconImage(size: 64)
                Text(title).font(.system(size: 17, weight: .bold)).padding(.top, 12)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                VStack(spacing: 8) {
                    Button(action: primary.1) { Text(primary.0).frame(maxWidth: .infinity) }
                        .buttonStyle(BoardButtonStyle(prominent: true, large: false, fills: true))
                        .keyboardShortcut(.defaultAction)
                    Button(action: secondary.1) { Text(secondary.0).frame(maxWidth: .infinity) }
                        .buttonStyle(BoardButtonStyle(prominent: false, large: false, fills: true))
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.top, 20)
            }
            .padding(.top, 28)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            .frame(width: 340)
            // Nearly solid, as on the board: what is behind a question must not read through it.
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(GlassColor.dialog))
            .glassSurface(cornerRadius: 26)
            .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .transition(.opacity)
    }
}
