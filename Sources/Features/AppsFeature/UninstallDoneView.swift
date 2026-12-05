import DesignSystem
import SwiftUI

/// After an uninstall: how many apps went, what they hold in the Trash, the largest ones, and the rest folded away.
struct UninstallDoneView: View {
    let model: AppsModel
    let summary: UninstallSummary
    let done: () -> Void
    @State private var showsAll = false
    @State private var deleted = false
    @State private var problem: String?

    private static let shown = 5

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(Palette.safe.gradient)
                Image(systemName: "checkmark").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            let count = summary.apps.count
            Text("\(count) \(count == 1 ? "app" : "apps") uninstalled").font(.system(size: 26, weight: .bold)).padding(.top, 18)
            Text(
                deleted
                    ? "\(Format.bytes(summary.bytes)) is free now."
                    : "\(Format.bytes(summary.bytes)) is in the Trash until you empty it."
            )
            .font(.system(size: 13))
            .foregroundStyle(.primary.opacity(0.7))
            .padding(.top, 6)
            list.frame(width: 440).padding(.top, 22)
            notes.padding(.top, 14)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Palette.checkFirst)
                    .padding(.top, 10)
            }
            HStack(spacing: 10) {
                if !deleted {
                    Button("Show in Trash") { revealInFinder(summary.trashURLs) }.secondaryActionStyle(large: true)
                    Button("Delete Now") { deleteNow() }
                        .secondaryActionStyle(large: true)
                        .help("Deletes only what this uninstall moved to the Trash")
                }
                Button("Done", action: done).primaryActionStyle().keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 30)
    }

    /// The largest apps, then one row for the rest that opens in place. The list scrolls inside a fixed height, so the
    /// buttons never move.
    private var list: some View {
        let first = Array(summary.apps.prefix(Self.shown))
        let rest = Array(summary.apps.dropFirst(Self.shown))
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(showsAll ? summary.apps : first) { app in row(app) }
                if !rest.isEmpty && !showsAll {
                    Button {
                        withAnimation(.smooth) { showsAll = true }
                    } label: {
                        HStack {
                            Text("\(rest.count) more \(rest.count == 1 ? "app" : "apps")").foregroundStyle(Palette.link)
                            Spacer()
                            Text(Format.bytes(rest.reduce(0) { $0 + $1.bytes })).fontWeight(.semibold).monospacedDigit()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.link)
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(height: min(CGFloat(min(summary.apps.count, Self.shown)) * 48 + (rest.isEmpty ? 8 : 48), 300))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func row(_ app: UninstallSummary.App) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: FileIcon.of(app.trashURL ?? "/Applications")).resizable().frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 13, weight: .semibold))
                Text(app.files == 0 ? "App" : "App and \(app.files) \(app.files == 1 ? "item" : "items")")
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.7))
            }
            Spacer()
            Text(Format.bytes(app.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
    }

    /// What did not go as chosen, one line each, only when it happened.
    @ViewBuilder private var notes: some View {
        VStack(spacing: 4) {
            if summary.alreadyGone > 0 {
                Text(summary.alreadyGone == 1 ? "1 item was already gone" : "\(summary.alreadyGone) items were already gone")
            }
            if let first = summary.reappeared.first {
                let count = summary.reappeared.count
                Text(
                    count == 1
                        ? "1 file came back right after: \(displayPath(first))"
                        : "\(count) files came back right after, like \(displayPath(first))"
                )
                .lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.primary.opacity(0.7))
        .frame(width: 440)
    }

    private func deleteNow() {
        Task {
            problem = await model.deleteFromTrash(summary.trashURLs)
            deleted = problem == nil
        }
    }
}
