import CleanEngine
import DesignSystem
import RuleFormat
import SwiftUI

/// After a scan that found nothing.
struct NothingToClean: View {
    let copy: FlowCopy
    let scanAgain: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SymbolTile(copy.byTool ? "sparkle" : "checkmark", color: copy.byTool ? AITool.color("") : Palette.safe, size: 64)
            Text(copy.emptyTitle).font(.system(size: 22, weight: .bold)).padding(.top, 18)
            Text(copy.emptyDetail)
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.top, 8)
            Button("Scan Again", action: scanAgain).secondaryActionStyle(large: true).padding(.top, 24)
        }
        .centeredInTab()
    }
}

struct SectionHeading: View {
    let title: String
    let bytes: Int64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            if bytes > 0 {
                Text(Format.bytes(bytes)).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).monospacedDigit()
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 16)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One rule's findings: checkbox, icon, name, where it is, how safe, and the size.
struct ResultRow: View {
    let group: FindingGroup
    let look: FindingGroup.Look
    let selected: Bool
    let focused: Bool
    let onToggle: () -> Void
    let onFocus: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(group.title, isOn: Binding(get: { selected }, set: { _ in onToggle() }))
                .toggleStyle(.boardCheckboxBoxOnly)
            ItemRowLabel(
                symbol: look.symbol, color: look.color, title: look.title(group.title),
                subtitle: FindingGroup.consequence(of: group.description) ?? group.detail, needsPassword: group.needsPassword,
                appIDs: group.appIDs)
            Spacer(minLength: 12)
            SafetyLabel(safety: group.safety).frame(width: 64, alignment: .leading)
            Text(Format.bytes(group.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(
                width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(perform: onFocus)
        .accessibilityAction(named: "Show items", onOpen)
    }
}

/// A rule that lists things by age, off until the person picks one: no checkbox, and a Choose… menu of ages.
struct AgeChoiceRow: View {
    let choice: AgeChoice
    let look: FindingGroup.Look
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 15, height: 1)
            ItemRowLabel(symbol: look.symbol, color: look.color, title: look.title(choice.name), subtitle: "Choose an age to list them")
                .help(choice.description)
            Spacer(minLength: 12)
            Menu("Choose…") {
                ForEach(CleanModel.ages, id: \.days) { age in
                    Button("Older than \(age.title)") { choose(age.days) }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.link)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }
}

/// Space a tool frees itself: no checkbox, and its command when it has one.
struct ManagedRow: View {
    let item: ManagedItem
    let look: FindingGroup.Look

    var body: some View {
        HStack(spacing: 12) {
            // A manual item is never selectable: the checkbox column stays empty so names line up.
            Color.clear.frame(width: 15, height: 1)
            ItemRowLabel(
                symbol: look.symbol, color: look.color, title: look.title(item.name),
                subtitle: FindingGroup.consequence(of: item.description) ?? "Removed in its own app", appIDs: item.appIDs
            )
            .help(item.description)
            Spacer(minLength: 12)
            if let command = item.manage {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .secondaryActionStyle()
            }
            SafetyLabel(safety: .manual).frame(width: 64, alignment: .leading)
            Text(Format.bytes(item.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(
                width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .contextMenu { Button("Show in Finder") { revealInFinder(item.paths) } }
    }
}

struct ItemRowLabel: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String
    var needsPassword = false
    /// The apps the row is about: the icon of the one installed shows in place of the tile.
    var appIDs: [String] = []

    var body: some View {
        HStack(spacing: 12) {
            RowIcon(symbol: symbol, color: color, appIDs: appIDs, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if needsPassword {
                        Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.primary.opacity(0.7))
                            .help("Needs your password").accessibilityLabel("Needs your password")
                    }
                }
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1).truncationMode(.tail)
            }
        }
    }
}

/// The focused group: what it is, why it is safe, what it removes, what is checked again, and what you can do with it.
struct ItemPanel: View {
    let group: FindingGroup
    let look: FindingGroup.Look
    let neverClean: (FindingGroup) -> Void
    let openRule: (String) -> Void
    /// When each item last changed, read once per group shown.
    @State private var changed: [String: Date] = [:]
    /// For installers: the installed app each one is for.
    @State private var installed: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RowIcon(symbol: look.symbol, color: look.color, appIDs: group.appIDs, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).font(.system(size: 15, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        SafetyLabel(safety: group.safety)
                        Button("Open Rule") { openRule(group.id) }.buttonStyle(.link).font(.system(size: 12))
                    }
                }
                Spacer(minLength: 0)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.description)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .foregroundStyle(.primary.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    heading(group.countLine)
                    ForEach(group.findings.prefix(50)) { finding in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(displayPath(finding.path))
                                    .font(.system(size: 11, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let changed = changed[finding.path] {
                                    Text("Changed \(Format.relative(changed))").font(.system(size: 11)).foregroundStyle(
                                        .primary.opacity(0.7))
                                }
                                if let app = installed[finding.path] {
                                    Text("\(app) is installed").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
                                }
                            }
                            Spacer(minLength: 12)
                            Text(Format.bytes(finding.bytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        }
                        .padding(.vertical, 4)
                    }
                    if group.findings.count > 50 {
                        Text("\(group.findings.count - 50) more").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
                    }
                    heading("Checked again before it goes")
                    ForEach(group.checks, id: \.self) { check in
                        Label {
                            Text(check).font(.system(size: 12))
                        } icon: {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.safe)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(.top, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            .task(id: group.id) {
                let paths = group.findings.prefix(50).map(\.path)
                let marks = group.marksInstalled
                installed = await Task.detached {
                    guard marks else { return [:] }
                    let apps = InstallerMatch.installedAppNames()
                    return Dictionary(
                        paths.compactMap { path in
                            InstallerMatch.app(forInstaller: URL(fileURLWithPath: path).lastPathComponent, apps: apps).map { (path, $0) }
                        }, uniquingKeysWith: { first, _ in first })
                }.value
                changed = await Task.detached {
                    Dictionary(
                        paths.compactMap { path in
                            (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]))?
                                .contentModificationDate.map { (path, $0) }
                        }, uniquingKeysWith: { first, _ in first })
                }.value
            }
            HStack(spacing: 8) {
                Button("Show in Finder") { revealInFinder(group.findings.map(\.path)) }.secondaryActionStyle()
                Button("Never Clean This") { neverClean(group) }.secondaryActionStyle()
            }
            .padding(.top, 12)
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.7)).padding(.top, 18).padding(.bottom, 6)
    }
}

extension FindingGroup {
    struct Look {
        let symbol: String
        let color: Color
        /// On AI Tools, the tool whose section the row sits in.
        var tool: String?

        /// The row's name without the tool's, which its section already says: "Old versions" under Claude Code.
        func title(_ name: String) -> String {
            guard let tool, name.contains(tool) else { return name }
            let rest = name.replacingOccurrences(of: tool, with: "").split(separator: " ").joined(separator: " ")
            guard !rest.isEmpty else { return name }
            return rest.prefix(1).uppercased() + rest.dropFirst()
        }
    }

    /// The tile of a row: its section's symbol and color, or the tool's color on AI Tools.
    func look(byTool: Bool) -> Look {
        let tool = AITool.name(forRuleID: id)
        return byTool
            ? Look(symbol: "sparkle", color: AITool.color(tool), tool: tool)
            : Look(symbol: StorageColors.symbol(category), color: StorageColors.color(category))
    }

    /// How many items it removes, never a path: the paths are listed right under it.
    var countLine: String {
        detail.contains(" item") || detail.contains(" project") ? detail : "\(findings.count) \(findings.count == 1 ? "item" : "items")"
    }

    /// What happens when it goes: a rule's description after its first sentence, like "Xcode makes them again."
    static func consequence(of description: String) -> String? {
        guard let end = description.range(of: ". ") else { return nil }
        let rest = description[end.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }
}

/// A row's icon: the app it is about when that app is installed, or else its section's tile.
struct RowIcon: View {
    let symbol: String
    let color: Color
    let appIDs: [String]
    let size: CGFloat

    var body: some View {
        if let icon = AppIcon.of(bundleIDs: appIDs) {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            SymbolTile(symbol, color: color, size: size)
        }
    }
}
