import AppKit
import CleanEngine
import CleanFeature
import DesignSystem
import Platform
import RuleFormat
import ServiceManagement
public import SwiftUI

public struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.hasFullDiskAccess) private var hasFullDiskAccess
    @State private var showsAddName = false
    @State private var namesProblem: String?
    @State private var newName = ""
    /// Bumped after the names change, so the list is read again.
    @State private var namesVersion = 0
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var warnsWhenLow = LowSpaceAlert.isOn
    @State private var notifiesTrashedApps = TrashWatcher.isOn
    @State private var hidesDockIcon = DockIcon.hidesWhenClosed
    @State private var loginProblem: String?
    @State private var removed = OperationsLog(home: FileManager.default.homeDirectoryForCurrentUser).totals()
    @State private var hasHelper = AdminHelper().isInstalled
    @State private var helperProblem: String?

    public init() {}

    /// What scans read, and whether macOS confirmed Full Disk Access.
    private var scopeLine: String {
        if hasFullDiskAccess { return "Your whole disk, with Full Disk Access" }
        return DiskAccess.probeState() == .unknown
            ? "Access not confirmed; some folders may be skipped" : "Your user folder, without Full Disk Access"
    }

    public var body: some View {
        @Bindable var app = app
        Form {
            Section("General") {
                Toggle(isOn: $opensAtLogin) {
                    Text("Open at login")
                    Text(loginProblem ?? "Shows free space in the menu bar")
                }
                .onChange(of: opensAtLogin) { _, on in setOpensAtLogin(on) }
                Toggle(isOn: $warnsWhenLow) {
                    Text("Warn when space is low")
                    Text("Below 10% free or 30 GB, whichever is less")
                }
                .onChange(of: warnsWhenLow) { _, on in
                    LowSpaceAlert.isOn = on
                    if on { LowSpaceAlert.askPermission() }
                }
                Toggle(isOn: $notifiesTrashedApps) {
                    Text("Tell me about apps dragged to the Trash")
                    Text("When one leaves its data behind; needs Full Disk Access")
                }
                .onChange(of: notifiesTrashedApps) { _, on in
                    TrashWatcher.isOn = on
                    if on { LowSpaceAlert.askPermission() }
                }
                Toggle(isOn: $hidesDockIcon) {
                    Text("Hide Dock icon")
                    Text("While the window is closed; the menu bar item stays")
                }
                .onChange(of: hidesDockIcon) { _, on in DockIcon.hidesWhenClosed = on }
            }
            Section("Updates") {
                Toggle(isOn: Bindable(app.updater).automaticallyChecks) {
                    Text("Check for updates automatically")
                    Text(app.updater.isAvailable ? "Once a day; a new version asks before it installs" : "Release builds check for updates")
                }
                .disabled(!app.updater.isAvailable)
                LabeledContent {
                    Button("Check Now") { app.updater.checkNow() }.buttonStyle(.link).disabled(!app.updater.isAvailable)
                } label: {
                    Text("GiveMySpaceBack \(app.updater.version)")
                }
            }
            Section("Scanning") {
                LabeledContent {
                    Button("Change…") { openFullDiskAccessSettings() }.buttonStyle(.link)
                } label: {
                    Text("What to scan")
                    Text(scopeLine)
                }
                LabeledContent {
                    Button("Add Folder…") { addFolder() }.buttonStyle(.link)
                } label: {
                    Text("Project folders")
                    Text("Build output is only looked for inside these folders")
                }
                ForEach(roots, id: \.self) { root in
                    LabeledContent {
                        Button("Remove") { setRoots(roots.filter { $0 != root }) }.buttonStyle(.link)
                    } label: {
                        Label(root, systemImage: "folder")
                    }
                }
            }
            Section("Removing") {
                Picker(selection: $app.settings.removalMode) {
                    Text("Delete right away").tag(RemovalMode.delete)
                    Text("Move to the Trash").tag(RemovalMode.trash)
                } label: {
                    Text("Safe items")
                    Text("Apps rebuild them when needed")
                }
                LabeledContent {
                    EmptyView()
                } label: {
                    Text("Review items and apps")
                    Text("Moved to the Trash, so you can put them back")
                }
                LabeledContent {
                    Button("Show…") { revealInFinder([app.clean.config.protectedURL.path]) }.buttonStyle(.link)
                } label: {
                    Text("Never clean")
                    Text(neverCleanSummary)
                }
                LabeledContent {
                    HStack(spacing: 10) {
                        if !neverCleanNames.isEmpty {
                            Menu("Remove") {
                                ForEach(neverCleanNames, id: \.self) { name in
                                    Button(name) { changeNames { $0.removeAll { $0 == .name(name) } } }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        Button("Add…") { showsAddName = true }.buttonStyle(.link)
                    }
                } label: {
                    Text("Folder names never cleaned")
                    Text(
                        namesProblem
                            ?? (neverCleanNames.isEmpty ? "None, like coverage or vendor" : neverCleanNames.joined(separator: ", ")))
                }
                .alert("Never clean folders named", isPresented: $showsAddName) {
                    TextField("Name, like coverage", text: $newName)
                    Button("Add") {
                        let name = newName.trimmingCharacters(in: .whitespaces)
                        newName = ""
                        guard !name.isEmpty, !name.contains("/") else { return }
                        changeNames { if !$0.contains(.name(name)) { $0.append(.name(name)) } }
                    }
                    Button("Cancel", role: .cancel) { newName = "" }
                } message: {
                    Text("Scans keep every folder or file with this exact name, wherever it is.")
                }
                LabeledContent {
                    if hasHelper { Button("Remove") { removeHelper() }.buttonStyle(.link) }
                } label: {
                    Text("Admin helper")
                    Text(
                        helperProblem
                            ?? (hasHelper
                                ? "Installed. Tasks that need an administrator run without asking for your password."
                                : "Not installed. macOS asks for your password once when a task needs it."))
                }
            }
            Section("History") {
                LabeledContent {
                    Button("Show Log") { NSWorkspace.shared.open(log.url) }.buttonStyle(.link).disabled(removed.since == nil)
                } label: {
                    Text("Removed so far")
                    Text(removedSummary)
                }
            }
            Section("Custom rules") {
                LabeledContent {
                    Button("Open Folder") {
                        try? FileManager.default.createDirectory(at: RuleLoader.defaultCustomFolder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(RuleLoader.defaultCustomFolder)
                    }
                    .buttonStyle(.link)
                } label: {
                    Text(displayPath(RuleLoader.defaultCustomFolder.path)).font(.system(.body, design: .monospaced))
                }
            }
        }
        .formStyle(.grouped)
        // The native form on the app's own tint, so Settings has the main window's colours.
        .scrollContentBackground(.hidden)
        .windowTint(.clean)
        .frame(width: 640, height: 620)
        .onChange(of: app.settings) { app.saveSettings() }
    }

    private var log: OperationsLog { OperationsLog(home: FileManager.default.homeDirectoryForCurrentUser) }

    /// "184 GB since 12 November", or that nothing was removed yet.
    private var removedSummary: String {
        guard let since = removed.since else { return "Nothing yet" }
        return "\(Format.bytes(removed.bytes)) since \(since.formatted(.dateTime.day().month(.wide)))"
    }

    /// The names on the Never Clean list, read each time Settings draws.
    private var neverCleanNames: [String] {
        let config = app.clean.config
        let entries = (try? ProtectedItems.load(from: config.protectedURL, home: config.home))?.entries ?? []
        _ = namesVersion
        return entries.compactMap { if case .name(let name) = $0 { name } else { nil } }
    }

    private func changeNames(_ change: @escaping (inout [ProtectedItems.Entry]) -> Void) {
        let config = app.clean.config
        do {
            try ProtectedItems.modify(at: config.protectedURL, home: config.home) { change(&$0.entries) }
            namesVersion += 1
            namesProblem = nil
        } catch {
            namesProblem = "Could not change the Never Clean list: \(error.localizedDescription)"
        }
    }

    /// What the Never Clean list holds: "3 folders and 1 kind of file".
    private var neverCleanSummary: String {
        let config = app.clean.config
        let entries = (try? ProtectedItems.load(from: config.protectedURL, home: config.home))?.entries ?? []
        var parts: [String] = []
        let counts = entries.reduce(into: (folders: 0, names: 0, rules: 0)) { counts, entry in
            switch entry {
            case .path: counts.folders += 1
            case .name: counts.names += 1
            case .rule: counts.rules += 1
            }
        }
        if counts.folders > 0 { parts.append("\(counts.folders) \(counts.folders == 1 ? "folder" : "folders")") }
        if counts.names > 0 { parts.append("\(counts.names) \(counts.names == 1 ? "kind of file" : "kinds of file")") }
        if counts.rules > 0 { parts.append("\(counts.rules) \(counts.rules == 1 ? "rule" : "rules")") }
        guard let last = parts.popLast() else { return "Nothing yet. Choose Never Clean This on an item." }
        return parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginProblem = nil
        } catch {
            loginProblem = "Could not change it: \(error.localizedDescription)"
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
    private var roots: [String] {
        app.settings.projectRoots ?? ["~/code", "~/Developer", "~/Projects", "~/src"]
    }

    private func setRoots(_ new: [String]) {
        app.settings.projectRoots = new
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let added = panel.urls.map { displayPath($0.path) }
        setRoots(Array(NSOrderedSet(array: roots + added)) as? [String] ?? roots + added)
    }

    /// Takes the admin helper away. It asks for no password: the helper removes its own permission.
    private func removeHelper() {
        Task {
            let removed = await Task.detached { AdminHelper().uninstall() }.value
            hasHelper = AdminHelper().isInstalled
            helperProblem = removed ? nil : "It could not be removed. Try again."
        }
    }
}
