import AppKit
public import CleanEngine
import DesignSystem
import Platform
import RuleFormat
public import SwiftUI

enum Project {
    static let repoURL = URL(literal: "https://github.com/onlywicked/give-my-space-back")
}

public struct RulesView: View {
    let model: RulesModel
    /// The latest scan results from every tab, so each rule shows what it matched on this Mac.
    let findings: () -> [Finding]
    @State private var selection: String?
    @State private var detail: RuleDetail?

    public init(model: RulesModel, findings: @escaping () -> [Finding]) {
        self.model = model
        self.findings = findings
    }

    public var body: some View {
        @Bindable var rules = self.model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Spacer()
                SearchField("Search rules", text: $rules.search).frame(width: 220)
                // With no match, the empty state offers New Rule itself.
                if !noMatches { Button("New Rule", action: newCustomRule).secondaryActionStyle() }
            }
            .frame(height: 30)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            if noMatches {
                // Shown over the whole tab, so it sits where every other tab's empty screen does.
                Color.clear
            } else {
                HStack(alignment: .top, spacing: 16) {
                    list
                    panel.frame(width: 360)
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
        }
        .overlay { if noMatches { noMatch } }
        .onAppear(perform: takeFocus)
        .onChange(of: rules.focus) { takeFocus() }
        .task(id: selection) {
            detail = nil
            if let selection { detail = await model.detail(for: selection) }
        }
        .onAppear {
            rules.reload(findings: findings())
            if selection == nil { selection = rules.sections.first?.rows.first?.id }
        }
    }

    private var list: some View {
        @Bindable var rules = self.model
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(rules.rules.count) rules").font(.system(size: 13, weight: .semibold))
                if !rules.errors.isEmpty {
                    Label(
                        "\(rules.errors.count) \(rules.errors.count == 1 ? "file has" : "files have") errors",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.checkFirst)
                    .help(rules.errors.map(\.description).joined(separator: "\n"))
                }
                Spacer()
                SortMenu(selection: $rules.sort)
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rules.sections, id: \.title) { section in
                        if !section.title.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(section.title).font(.system(size: 13, weight: .semibold))
                                Text("\(section.rows.count) \(section.rows.count == 1 ? "rule" : "rules")")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary.opacity(0.7))
                            }
                            .padding(.horizontal, 10)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                            RuleRowView(row: row, selected: row.id == selection)
                                .rowDivider(index > 0 && row.id != selection)
                                .onTapGesture { selection = row.id }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder
    private var panel: some View {
        Group {
            if let detail, detail.row.id == selection {
                RuleDetailView(
                    detail: detail,
                    isOn: Binding(
                        get: { model.rules.first { $0.id == detail.row.id }?.isOn ?? true },
                        set: { model.setRule(detail.row.id, on: $0) }),
                    edit: { edit(detail) })
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private var noMatch: some View {
        VStack(spacing: 0) {
            SymbolTile("checklist", color: Color(red: 0.19, green: 0.72, blue: 0.45), size: 56)
            Text("No rule matches “\(model.search)”").font(.system(size: 20, weight: .bold)).padding(.top, 16)
            Text("Write one, and Clean starts finding it on the next scan.")
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.top, 6)
            Button("New Rule", action: newCustomRule).secondaryActionStyle().padding(.top, 20)
        }
        .centeredInTab()
    }

    private var noMatches: Bool { model.visible.isEmpty && !model.search.isEmpty }

    private func takeFocus() {
        guard let id = model.focus else { return }
        model.search = ""
        selection = id
        model.focus = nil
    }

    /// Your rule opens as it is. A built-in one ships inside the app, so you edit your own copy: it is made, selected
    /// and opened, and the built-in rule turns off.
    private func edit(_ detail: RuleDetail) {
        if detail.isYours {
            NSWorkspace.shared.open(detail.file)
        } else if let copy = model.editCopy(of: detail.row.id) {
            selection = detail.row.id + ".copy"
            NSWorkspace.shared.open(copy)
        }
    }

    private func newCustomRule() {
        let folder = RuleLoader.defaultCustomFolder.appendingPathComponent("my-rule", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("rule.yaml")
        if !FileManager.default.fileExists(atPath: file.path) {
            try? """
            id: my.rule
            name: My rule
            version: 1
            category: app-caches
            description: >-
              What this folder is and how it comes back.
            safety: check-first
            find:
              paths: [~/Library/Caches/com.example.app]
            """.write(to: file, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(file)
    }
}

/// One rule: its section's tile, name, where it looks, how safe, and what it found on this Mac.
struct RuleRowView: View {
    let row: RuleRow
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(row.category.tileSymbol, color: row.category.tileColor)
                .opacity(row.isOn ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(row.looksIn).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if row.isOn {
                SafetyLabel(safety: row.safety).frame(width: 52, alignment: .leading)
            } else {
                Text("Off").font(.caption.weight(.medium)).foregroundStyle(.primary.opacity(0.7)).frame(width: 52, alignment: .leading)
            }
            Text(row.matchCount > 0 ? Format.bytes(row.matchBytes) : "")
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
    }
}

/// The selected rule: what it removes, where it looks, what it never removes, its tests, and its file.
struct RuleDetailView: View {
    let detail: RuleDetail
    @Binding var isOn: Bool
    /// Opens your rule file, or for a built-in rule makes your own copy first.
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                SymbolTile(detail.row.category.tileSymbol, color: detail.row.category.tileColor, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.row.name).font(.system(size: 15, weight: .bold))
                    Text(detail.isYours ? "Yours" : "Built in, open source")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.7))
                }
                Spacer(minLength: 8)
                Toggle("Use this rule", isOn: $isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(isOn ? "Scans use this rule" : "Scans skip this rule until you turn it on")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(detail.description)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    heading("Looks in")
                    ForEach(detail.places, id: \.self) { place in
                        Text(place).font(.system(size: 11, design: .monospaced)).lineLimit(2).truncationMode(.middle).padding(.vertical, 2)
                    }
                    if !detail.neverRemoves.isEmpty {
                        heading("Never removes")
                        ForEach(detail.neverRemoves, id: \.self) { text in
                            Text(text).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.85)).padding(.vertical, 2)
                        }
                    }
                    if detail.row.matchCount > 0 || detail.row.keptCount > 0 {
                        heading("On this Mac")
                        Text(onThisMac).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.85))
                    }
                    tests.padding(.top, 16)
                    Button("Report a problem with this rule") {
                        NSWorkspace.shared.open(
                            Project.repoURL.appendingPathComponent("issues/new").appending(queryItems: [
                                .init(name: "template", value: "rule-problem.yml"),
                                .init(name: "title", value: "Rule problem: \(detail.row.id)"),
                            ]))
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                    .padding(.top, 8)
                }
                .padding(.top, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                if !detail.isYours {
                    Button("Show") { NSWorkspace.shared.open(detail.file) }
                        .secondaryActionStyle()
                        .help("Opens the rule as it ships in the app, to read")
                }
                Button("Edit Rule", action: edit)
                    .secondaryActionStyle()
                    .help(detail.isYours ? "Opens your rule file" : "Makes your own copy to change, and turns this one off")
            }
            .padding(.top, 12)
        }
        .padding(18)
    }

    private var onThisMac: String {
        let found = detail.row.matchCount - detail.row.keptCount
        var parts: [String] = []
        if found > 0 { parts.append("Found \(Format.bytes(detail.row.matchBytes)) in the last scan.") }
        if detail.row.keptCount > 0 { parts.append("Kept \(detail.row.keptCount) because a check said so.") }
        return parts.joined(separator: " ")
    }

    @ViewBuilder
    private var tests: some View {
        if let error = detail.fixtureError {
            Label("Its tests could not run: \(error)", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Palette.checkFirst)
        } else if detail.fixturesTotal == 0 {
            Text("No tests yet").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
        } else if detail.fixturesPassed == detail.fixturesTotal {
            Label("\(detail.fixturesTotal) \(detail.fixturesTotal == 1 ? "test passes" : "tests pass")", systemImage: "checkmark")
                .font(.system(size: 12))
                .foregroundStyle(Palette.safe)
        } else {
            Label("\(detail.fixturesPassed) of \(detail.fixturesTotal) tests pass", systemImage: "xmark")
                .font(.system(size: 12))
                .foregroundStyle(Palette.checkFirst)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.7)).padding(.top, 16).padding(.bottom, 4)
    }
}

extension RuleDetail {
    var isYours: Bool { row.source == "Custom" }
}
