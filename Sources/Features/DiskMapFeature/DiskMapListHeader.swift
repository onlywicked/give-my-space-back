import DesignSystem
import SwiftUI

/// Above the list: sizing progress while the first pass runs, then the count, the total, Select and the sort.
struct DiskMapListHeader: View {
    let model: DiskMapModel

    var body: some View {
        @Bindable var model = self.model
        if model.isLoading {
            let measured = model.items.count
            let all = measured + model.pending.count
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Sizing folders").font(.system(size: 13, weight: .semibold))
                    Text("\(measured) of \(all)").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
                }
                ProgressLine(fraction: Double(measured) / Double(max(all, 1))).frame(width: 110)
            }
        } else {
            HStack(spacing: 8) {
                let count = model.items.count
                Text("\(count) \(count == 1 ? "folder" : "folders")").font(.system(size: 13, weight: .semibold))
                let sizing = model.sizingStopped ? 0 : model.stillSizing.count
                Text(Format.bytes(model.totalBytes) + (sizing > 0 ? " + \(sizing) still sizing" : ""))
                    .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
                Spacer()
                if model.isSelecting {
                    Button("Done") { model.isSelecting = false }.secondaryActionStyle()
                } else {
                    if model.canSelectAny {
                        Button("Select") { model.isSelecting = true }.secondaryActionStyle().disabled(model.isLoading)
                    }
                    SortMenu(selection: $model.sort)
                }
            }
        }
    }
}
