import AppInventory
import DesignSystem
public import SwiftUI

/// A line above the app list when apps in the Trash left data behind, opening the sheet that removes it.
struct TrashedBanner: View {
    let model: TrashedAppsModel

    var body: some View {
        if !model.apps.isEmpty {
            let count = model.apps.count
            HStack(spacing: 8) {
                Image(systemName: "trash").foregroundStyle(Palette.warning).accessibilityHidden(true)
                Text("\(count == 1 ? "1 app" : "\(count) apps") in the Trash left \(Format.bytes(model.bytes)) behind")
                    .foregroundStyle(.primary.opacity(0.9))
                Spacer()
                Button("Review…") { model.showsSheet = true }.buttonStyle(.link)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.07)))
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
    }
}

/// Each app in the Trash with the data it left, a box per file, and one button that moves the ticked files to the Trash.
public struct TrashedAppsSheet: View {
    let model: TrashedAppsModel
    @Environment(\.dismiss) private var dismiss

    public init(model: TrashedAppsModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Leftovers of apps in the Trash").font(.system(size: 15, weight: .bold))
            Text("Dragging an app to the Trash leaves its data behind. These files belong to apps no longer installed.")
                .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            // As tall as the list, scrolling only past 360 points.
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: 360)
            HStack(spacing: 8) {
                if let failure = model.lastFailures.first {
                    let more = model.lastFailures.count - 1
                    Text(
                        "Could not move \(URL(fileURLWithPath: failure.path).lastPathComponent): \(failure.reason)\(more > 0 ? ", and \(more) more" : "")"
                    )
                    .font(.system(size: 12)).foregroundStyle(Palette.checkFirst).lineLimit(2)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(model.chosenCount == 1 ? "Move 1 Item to the Trash" : "Move \(model.chosenCount) Items to the Trash") {
                    Task {
                        await model.removeChosen()
                        if model.lastFailures.isEmpty { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.chosenCount == 0 || model.isRemoving)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 560)
        .onChange(of: model.apps.isEmpty) { _, empty in if empty { dismiss() } }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.apps) { app in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(app.name).font(.system(size: 13, weight: .semibold))
                    Text(Format.bytes(app.bytes)).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                    Spacer()
                    Button("Don’t Ask Again") { model.mute(app) }.buttonStyle(.link).font(.system(size: 12))
                }
                .padding(.top, 8)
                ForEach(app.leftovers) { leftover in
                    FileRow(
                        path: leftover.url.path, note: leftover.label, status: leftover.checkFirst ? .review : .auto,
                        bytes: leftover.bytes, needsPassword: leftover.needsPassword,
                        toggle: Binding(get: { model.isChosen(leftover) }, set: { _ in model.toggle(leftover) }))
                }
            }
        }
    }
}
