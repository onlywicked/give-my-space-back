import DesignSystem
import DiskUsage
import SwiftUI

/// After cleaning: the space that came back, the disk now, what still sits in the Trash, and why anything was kept.
struct DoneView: View {
    let model: CleanModel
    let summary: DoneSummary
    @State private var deletedFromTrash = false
    @State private var deleting = false
    @State private var trashProblem: String?

    /// Read once, fresh: this screen shows the space just freed.
    @State private var disk = DiskSpace.current(maxAge: 0)

    var body: some View {
        let inTrash = deletedFromTrash ? 0 : summary.bytesInTrash
        let freed = summary.bytesFreedNow + (deletedFromTrash ? summary.bytesInTrash : 0)
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(Palette.safe.gradient)
                Image(systemName: "checkmark").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            HeroSize(caption: "", value: Format.bytes(freed), suffix: "freed").padding(.top, 14)
            VStack(spacing: 12) {
                StorageBar(segments: segments(disk: disk), total: disk.total, height: 12)
                Text("\(Format.bytes(disk.free)) free of \(Format.bytes(disk.total))")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.7))
            }
            .frame(width: 720)
            .padding(.top, 28)
            if inTrash > 0 { trashRow(inTrash).padding(.top, 26) }
            if let trashProblem {
                Label(trashProblem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.checkFirst)
                    .padding(.top, 10)
            }
            if !summary.skipReasons.isEmpty { kept.padding(.top, 18) }
            Button("Done") { model.finish() }
                .primaryActionStyle()
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)
        }
        .centeredInTab()
    }

    /// What uses the disk now. The breakdown was measured before cleaning, so whatever it does not name counts as Other.
    private func segments(disk: DiskSpace) -> [StorageSegment] {
        guard let breakdown = model.storage else {
            return [StorageSegment(label: "Used", bytes: disk.used, color: StorageColors.color(.other))]
        }
        let named = breakdown.parts.filter { $0.kind != .other }
        let other = max(0, disk.used - named.reduce(0) { $0 + $1.bytes })
        return named.map { StorageSegment(label: StorageColors.label($0.kind), bytes: $0.bytes, color: StorageColors.color($0.kind)) }
            + [StorageSegment(label: StorageColors.label(.other), bytes: other, color: StorageColors.color(.other))]
    }

    /// Review items wait in the Trash until it is emptied; this deletes only the items this cleanup moved there.
    private func trashRow(_ bytes: Int64) -> some View {
        HStack(spacing: 12) {
            SymbolTile("trash.fill", color: Color(nsColor: .systemRed), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Format.bytes(bytes)) in the Trash").font(.system(size: 13, weight: .semibold))
                Text("Review items you can still put back").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
            }
            Spacer(minLength: 16)
            Button("Show in Trash") { revealInFinder(summary.trashURLs) }.secondaryActionStyle()
            Button(deleting ? "Deleting…" : "Delete Now") { deleteFromTrash() }
                .secondaryActionStyle()
                .disabled(deleting)
                .help("Deletes only the items this cleanup moved to the Trash")
        }
        .padding(.horizontal, 14)
        .frame(width: 560, height: 56)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    private var kept: some View {
        VStack(spacing: 4) {
            let count = summary.skipped.count
            Text("\(count) \(count == 1 ? "item was" : "items were") kept on the final check")
                .font(.system(size: 12, weight: .semibold))
            ForEach(summary.skipReasons, id: \.reason) { item in
                Text("\(item.words): \(item.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.7))
            }
        }
    }

    private func deleteFromTrash() {
        deleting = true
        let paths = summary.trashURLs
        Task {
            trashProblem = await model.freeNow(paths)
            deletedFromTrash = trashProblem == nil
            deleting = false
        }
    }
}
