import CleanEngine
import DesignSystem
import Platform
import SwiftUI

/// One group's items in a table, with an inspector for the selected item.
struct ReviewView: View {
    let model: CleanModel
    let group: FindingGroup
    let onBack: () -> Void
    @State private var focused: String?
    @State private var keys = ModifierKeys()
    @State private var confirmDelete = false
    @Environment(\.removalMode) private var removalMode

    private var current: FindingGroup { model.groups.first { $0.id == group.id } ?? group }
    private var kept: [Finding] { model.kept.filter { $0.ruleID == group.id } }
    private var selectedHere: [Finding] { current.findings.filter { model.selected.contains($0.id) } }
    private var selectedBytes: Int64 { selectedHere.reduce(0) { $0 + $1.bytes } }
    private var deletes: Bool { keys.option || removalMode == .delete }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    table
                }
                .padding(.leading, 28)
                .padding(.top, 10)
                inspector
                    .frame(width: 318)
                    .padding(.trailing, 12)
                    .padding(.top, 8)
            }
            BottomBar {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(selectedHere.count) of \(current.findings.count) selected").fontWeight(.semibold)
                    Text(Format.bytes(selectedBytes)).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
                }
                HStack(spacing: 12) {
                    Button("All") { model.selected.formUnion(current.findings.map(\.id)) }
                    Button("None") { model.selected.subtract(current.findings.map(\.id)) }
                }
                .buttonStyle(.link)
                .foregroundStyle(Palette.link)
            } trailing: {
                if removalMode == .trash {
                    Text("Hold ⌥ to delete immediately").font(.system(size: 11)).foregroundStyle(Palette.tertiaryText)
                }
                Button(deletes ? "Delete \(Format.bytes(selectedBytes)) Immediately" : "Move \(Format.bytes(selectedBytes)) to Trash") {
                    if deletes { confirmDelete = true } else { Task { await removeHere(.trash) } }
                }
                .primaryActionStyle()
                .disabled(selectedBytes == 0 || model.isRemoving)
            }
        }
        .confirmationDialog("Delete \(Format.bytes(selectedBytes)) immediately?", isPresented: $confirmDelete) {
            Button("Delete Immediately", role: .destructive) { Task { await removeHere(.delete) } }
        } message: {
            Text("These items skip the Trash and cannot be put back.")
        }
        .onAppear { focused = current.findings.first?.id }
    }

    /// Removes only this group's selected items, leaving other groups' selections alone.
    private func removeHere(_ mode: RemovalMode) async {
        let others = model.selected.subtracting(current.findings.map(\.id))
        model.selected.subtract(others)
        await model.remove(mode: mode)
        model.selected.formUnion(others)
        onBack()
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Back to results")
            Text(current.title).font(.system(size: 20, weight: .bold))
            Text(Format.bytes(current.bytes)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            Text("\(current.findings.count) items").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
            if !kept.isEmpty {
                Text("\(kept.count) kept").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
            }
        }
    }

    private var table: some View {
        GroupedSection {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Color.clear.frame(width: 16)
                    Text("Folder").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Size").frame(width: 70, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.tertiaryText)
                .padding(.horizontal, 16)
                .frame(height: 30)
                Divider().opacity(0.4)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(current.findings) { finding in
                            row(finding, kept: nil)
                        }
                        ForEach(kept) { finding in
                            row(finding, kept: finding.keptReason)
                        }
                    }
                    .padding(4)
                }
            }
        }
        .padding(.bottom, 12)
    }

    private func row(_ finding: Finding, kept: KeepReason?) -> some View {
        let isFocused = focused == finding.id
        let url = URL(fileURLWithPath: finding.path)
        return HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { model.selected.contains(finding.id) }, set: { _ in model.toggle(finding) }))
                .toggleStyle(.boardCheckboxBoxOnly)
                .disabled(kept != nil)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)")
                    .lineLimit(1).truncationMode(.middle)
                Text(kept.map { "Kept: \($0.explanation)" } ?? displayPath(url.deletingLastPathComponent().path))
                    .font(.system(size: 11))
                    .foregroundStyle(kept != nil ? Palette.checkFirst : (isFocused ? Color.white.opacity(0.85) : Palette.secondaryText))
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.bytes(finding.bytes)).monospacedDigit().frame(width: 70, alignment: .trailing)
        }
        .font(.system(size: 13))
        .foregroundStyle(kept != nil ? Color.white.opacity(0.7) : .white)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 9).fill(isFocused ? Color(red: 0.18, green: 0.44, blue: 0.88) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { focused = finding.id }
    }

    private var inspector: some View {
        let finding = (current.findings + kept).first { $0.id == focused }
        return VStack(alignment: .leading, spacing: 16) {
            if let finding {
                let url = URL(fileURLWithPath: finding.path)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)")
                        .font(.system(size: 15, weight: .bold)).lineLimit(2)
                    Text(displayPath(url.deletingLastPathComponent().deletingLastPathComponent().path))
                        .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1).truncationMode(.middle)
                    Text(Format.bytes(finding.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                section("Why it is safe") {
                    Text(current.description + (current.rebuild.map { " Rebuilt by \($0)." } ?? ""))
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
                if let reason = finding.keptReason {
                    section("Kept") {
                        Label(reason.explanation.prefix(1).uppercased() + reason.explanation.dropFirst(), systemImage: "shield")
                            .font(.system(size: 12)).foregroundStyle(Palette.checkFirst)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Found by").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.tertiaryText)
                    Text(finding.ruleID).font(.system(size: 12, design: .monospaced))
                    Text("\(finding.source) rules").font(.system(size: 11)).foregroundStyle(Palette.tertiaryText)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.2)))
                Spacer()
                Button("Show in Finder") { revealInFinder([finding.path]) }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
            } else {
                Spacer()
                Text("Select an item").foregroundStyle(Palette.tertiaryText).frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
        .padding(.bottom, 12)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.tertiaryText)
            content()
        }
    }
}
