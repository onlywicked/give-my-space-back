import AppKit
public import SwiftUI

/// The window's tab switch: labels on one glass bar with a single selection pill that slides between them, and no
/// dividers. Command-1 and onward pick a tab. The bar is drawn here, as on the boards, not left to the toolbar.
///
/// The pill is one solid view that moves, so it never fades. Every label keeps the width of its bold form, so nothing
/// shifts when the selection changes. The labels inside the pill are a second, dark copy clipped to the pill: a label is
/// light or dark depending on whether the pill covers it, never a grey in between.
public struct TabSwitch<Tab: Hashable & Identifiable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String

    public init(_ tabs: [Tab], selection: Binding<Tab>, title: @escaping (Tab) -> String) {
        self.tabs = tabs
        self._selection = selection
        self.title = title
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                Button {
                    withAnimation(.smooth(duration: 0.3)) { selection = tab }
                } label: {
                    label(tab, weight: .regular, color: Color.primary.opacity(0.78))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(min(index + 1, 9))")), modifiers: .command)
                .anchorPreference(key: TabFrames.self, value: .bounds) { [AnyHashable(tab.id): $0] }
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(tab == selection ? [.isSelected] : [])
            }
        }
        .overlayPreferenceValue(TabFrames.self) { frames in
            GeometryReader { proxy in
                if let anchor = frames[AnyHashable(selection.id)] {
                    let rect = proxy[anchor]
                    ZStack(alignment: .topLeading) {
                        Capsule()
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                        HStack(spacing: 2) {
                            ForEach(tabs) { tab in
                                label(tab, weight: .semibold, color: Color(red: 0.067, green: 0.075, blue: 0.094))
                            }
                        }
                        .mask(alignment: .topLeading) {
                            Capsule().frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                        }
                    }
                    // Every change of tab slides the pill, however the tab was picked.
                    .animation(.smooth(duration: 0.3), value: rect)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(3)
        .background {
            Capsule()
                .fill(TabBarColor.fill)
                .overlay { Capsule().strokeBorder(TabBarColor.edge, lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.25), radius: 7, y: 4)
        }
    }

    /// One label, as wide as its bold form whatever weight it is drawn in.
    private func label(_ tab: Tab, weight: Font.Weight, color: Color) -> some View {
        ZStack {
            Text(title(tab)).font(.system(size: 13, weight: .semibold)).hidden()
            Text(title(tab)).font(.system(size: 13, weight: weight)).foregroundStyle(color)
        }
        .padding(.horizontal, 13)
        .frame(height: 28)
        .contentShape(Capsule())
    }
}

/// Where each tab's label sits, so the pill can be placed over the selected one.
private struct TabFrames: PreferenceKey {
    static var defaultValue: [AnyHashable: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The tab bar's capsule, as on the boards: a faint white layer with a light edge in dark mode, the same in black on the
/// light-mode wash.
enum TabBarColor {
    static let fill = Color(
        nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.05)
        })
    static let edge = Color(
        nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.08)
        })
}
