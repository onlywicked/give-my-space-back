import DesignSystem
import DiskUsage
import SwiftUI

/// A row waiting for its size while a folder is measured.
struct SizingPlaceholder: View {
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Color.primary.opacity(0.1)).frame(width: 90, height: 8)
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: 60, height: 6)
            }
            Spacer()
            Capsule().fill(Color.primary.opacity(0.08)).frame(width: 36, height: 8)
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .accessibilityHidden(true)
    }
}

/// What the list cannot show: the system's share of the disk and space macOS frees on its own.
struct DiskNotes: View {
    let model: DiskMapModel

    var body: some View {
        let disk = DiskSpace.current()
        let hidden = max(0, disk.used - model.totalBytes)
        return VStack(alignment: .leading, spacing: 6) {
            if hidden > 0 { Text("About \(Format.bytes(hidden)) more is in system and hidden areas not shown here.") }
            // APFS copies share their blocks until one changes, so files can add up to more than the disk uses.
            if model.totalBytes > disk.used {
                Text("Some files share the same space on disk, so these folders add up to more than the disk uses.")
            }
            if disk.purgeable > 0 {
                Text("About \(Format.bytes(disk.purgeable)) is purgeable: macOS frees it when space runs low.")
            }
            if !model.otherSnapshots.isEmpty {
                let apps = model.otherSnapshots.formatted(.list(type: .and))
                let who = model.otherSnapshots.count == 1 ? "it removes them" : "they remove them"
                Text("\(apps) keeps snapshots of this disk: files deleted since keep using space until \(who).")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.primary.opacity(0.7))
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row's checkbox in Select mode; a blank of the same width where the item cannot be chosen.
struct SelectBox: View {
    let model: DiskMapModel
    let item: DiskItem

    var body: some View {
        if model.canSelect(item) {
            Toggle(
                item.label,
                isOn: Binding(
                    get: { model.selection.contains(item.id) },
                    set: { on in if on { model.selection.insert(item.id) } else { model.selection.remove(item.id) } })
            )
            .toggleStyle(.boardCheckboxBoxOnly)
        } else {
            Color.clear.frame(width: 15, height: 15).help("This one can’t be moved to the Trash from here")
        }
    }
}
