import DesignSystem
import DiskUsage
import Platform
import SwiftUI

/// Largest Files: the biggest files anywhere in the folder, and the focused one's details.
struct LargestFilesSection: View {
    let model: DiskMapModel
    @Binding var message: String?
    @State private var focusedID: String?

    private var focused: DiskItem? { model.largestFiles.first { $0.id == focusedID } ?? model.largestFiles.first }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Largest files in \(model.current == model.volume ? "Macintosh HD" : model.current.lastPathComponent)")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if model.isFindingFiles { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, 10)
                .frame(height: 40)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.largestFiles.enumerated()), id: \.element.id) { index, file in
                            row(file).rowDivider(index > 0 && focused?.id != file.id)
                        }
                        if model.isFindingFiles && model.largestFiles.isEmpty { ForEach(0..<4, id: \.self) { _ in SizingPlaceholder() } }
                        if model.largestFilesPartial {
                            Text("Stopped after two minutes, so a few large files may be missing.")
                                .font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).padding(10)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(minWidth: 320, maxWidth: .infinity)
            if let focused { panel(focused).frame(width: 360) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: model.current) { await model.findLargestFiles() }
    }

    private func row(_ file: DiskItem) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: FileIcon.of(file.url.path)).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(displayPath(file.url.deletingLastPathComponent().path)).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(Format.bytes(file.bytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused?.id == file.id ? Color.primary.opacity(0.1) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { focusedID = file.id }
        .contextMenu {
            Button("Show in Finder") { revealInFinder([file.url.path]) }
            Button("Move to Trash") { Task { message = await model.remove(file, mode: .trash) } }
        }
    }

    private func panel(_ file: DiskItem) -> some View {
        let changed = (try? file.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: FileIcon.of(file.url.path)).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).font(.system(size: 15, weight: .bold)).lineLimit(2)
                    if let changed {
                        Text("Last changed \(changed.formatted(.dateTime.month(.wide).year()))").font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.7))
                    }
                }
            }
            Text(displayPath(file.url.path)).font(.system(size: 11, design: .monospaced)).lineLimit(3).truncationMode(.middle)
                .padding(.top, 18)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button("Show in Finder") { revealInFinder([file.url.path]) }.secondaryActionStyle()
                Button("Move to Trash") { Task { message = await model.remove(file, mode: .trash) } }.secondaryActionStyle()
                    .disabled(PathSafety(home: model.home).check(file.url) != .ok)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

/// Select mode's bar: how much the ticked items free, Review in Clean for this folder, and Move to the Trash.
struct DiskMapSelectBar: View {
    let model: DiskMapModel
    let reviewInClean: ((URL) -> Void)?
    @Binding var message: String?

    var body: some View {
        let count = model.selection.count
        BottomBar {
            VStack(alignment: .leading, spacing: 3) {
                Text(count == 0 ? "No items selected" : "\(count) selected").fontWeight(.semibold)
                Text(count == 0 ? "Tick items to move them to the Trash" : "\(Format.bytes(model.selectedBytes)) goes to the Trash")
                    .font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
            }
        } trailing: {
            if let reviewInClean, model.current != model.volume {
                Button("Review in Clean") { reviewInClean(model.current) }.secondaryActionStyle()
                    .help("See what Clean finds in this folder")
            }
            Button(count == 0 ? "Move to the Trash" : "Move \(count) to the Trash") {
                Task { message = await model.removeSelected() }
            }
            .primaryActionStyle()
            .disabled(count == 0)
        }
    }
}
