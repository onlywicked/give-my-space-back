import DesignSystem
import DiskUsage
import Foundation
import SwiftUI

/// What changed since the last measurement: a line in the top bar and a label beside each item that changed a lot.
extension DiskMapView {
    /// When the sizes on screen were measured, or how the folder changed since the last time.
    var sinceLine: String? {
        if model.isLoading { return nil }
        if let savedAt = model.savedAt { return "Measured \(Self.ago(savedAt))" }
        guard let growth = model.growth else { return nil }
        let when = Self.ago(growth.since)
        guard Growth.isNotable(growth.total, folderTotal: model.totalBytes) else { return "About the same as \(when)" }
        return "\(Format.bytes(abs(growth.total))) \(growth.total > 0 ? "more" : "less") than \(when)"
    }

    static func ago(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "a moment ago" : Format.relative(date)
    }

    /// "+8.4 GB" beside an item that grew a lot since the last measurement, "−3.6 GB" beside one that shrank.
    @ViewBuilder
    func growthLabel(_ item: DiskItem) -> some View {
        if let growth = model.growth, case let change = growth.change(of: item), Growth.isNotable(change, folderTotal: model.totalBytes) {
            Text("\(change > 0 ? "+" : "\u{2212}")\(Format.bytes(abs(change)))")
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(change > 0 ? Palette.warning : Palette.safe)
        }
    }
}
