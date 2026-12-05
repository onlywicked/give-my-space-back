import AppInventory
import DesignSystem
import SwiftUI

/// A small tinted capsule beside a name: Running, Broken.
struct StatusBadge: View {
    let text: String
    let color: Color

    init(_ text: String, color: Color) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}

/// While the first list of apps loads: each app as soon as it is found, then placeholders for the rest.
struct AppsLoadingView: View {
    let model: AppsModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Finding your apps").font(.system(size: 13, weight: .semibold))
                    if !model.foundSoFar.isEmpty {
                        Text("\(model.foundSoFar.count) so far").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                    }
                    Spacer()
                    Button("Stop") { model.stop() }.secondaryActionStyle().keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 16)
                .frame(height: 30)
                HStack(spacing: 10) {
                    Text("Working out sizes").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                    ProgressLine(
                        fraction: model.expectedCount > 0 ? Double(model.foundSoFar.count) / Double(model.expectedCount) : 0,
                        colors: [Color(red: 0.49, green: 0.72, blue: 1), .blue]
                    )
                    .frame(width: 160)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(model.foundSoFar.enumerated()), id: \.element.id) { index, app in
                            AppRow(
                                app: app, bytes: model.uninstallBytes(app), selected: false, focused: false, first: index == 0,
                                toggle: {}, focus: {}
                            )
                            .disabled(true)
                        }
                        ForEach(0..<4, id: \.self) { index in placeholder(index).rowDivider(index > 0 || !model.foundSoFar.isEmpty) }
                    }
                    .padding(.horizontal, 8)
                }
                .scrollDisabled(true)
            }
            Text("Pick an app to see what goes with it")
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.7))
                .frame(width: 360)
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .accessibilityLabel("Finding your apps")
    }

    /// A row still to come, lined up with the real rows.
    private func placeholder(_ index: Int) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Color.primary.opacity(0.1)).frame(width: CGFloat(120 + (index * 37) % 90), height: 9)
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: CGFloat(80 + (index * 23) % 60), height: 7)
            }
            Spacer()
            Capsule().fill(Color.primary.opacity(0.08)).frame(width: 52, height: 9)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }
}

/// A search that matches nothing in one section.
struct NoMatchView: View {
    let title: String
    let detail: String
    let clear: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SymbolTile("magnifyingglass", color: Color(red: 0.42, green: 0.455, blue: 0.52), size: 64)
            Text(title).font(.system(size: 20, weight: .bold)).padding(.top, 16)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.top, 6)
            Button("Clear Search", action: clear).secondaryActionStyle(large: true).padding(.top, 20)
        }
        .centeredInTab()
    }
}

/// A check that was stopped before it finished, with a button to run it again.
struct StoppedView: View {
    let title: String
    let button: String
    let again: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SymbolTile("pause", color: Color(red: 0.42, green: 0.455, blue: 0.52), size: 56)
            Text(title).font(.system(size: 20, weight: .bold)).padding(.top, 16)
            Button(button, action: again).secondaryActionStyle(large: true).padding(.top, 20)
        }
        .centeredInTab()
    }
}
