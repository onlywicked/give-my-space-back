import AppInventory
import DesignSystem
public import SwiftUI

/// Apps tab: uninstall apps with what goes with them, or manage what starts at login.
public struct AppsView: View {
    let model: AppsModel
    @State private var message: String?
    @State private var showsAccess = false
    @State private var confirmsQuit = false
    @State private var didNotQuit: [String] = []
    @State private var focusedID: String?

    public init(model: AppsModel) { self.model = model }

    public var body: some View {
        @Bindable var model = self.model
        VStack(spacing: 0) {
            if !model.hasLoaded && !model.isLoading {
                StartScreen(
                    "Uninstall apps completely", line: "Each app with the settings, caches and helpers it leaves behind.",
                    button: "Find Your Apps"
                ) { Task { await model.load() } }
            } else if let summary = model.lastUninstall {
                UninstallDoneView(model: model, summary: summary) { model.lastUninstall = nil }
            } else {
                HStack(spacing: 12) {
                    SectionSwitch(
                        AppsModel.Section.allCases, selection: $model.section, title: \.rawValue,
                        count: {
                            $0 == .startup
                                ? model.startupItems.count + model.loginItems.count
                                : $0 == .updates && model.updates.hasLoaded ? model.updates.updates.count : nil
                        })
                    Spacer()
                    switch model.section {
                    case .uninstall: SearchField("Search apps", text: $model.search).frame(width: 220)
                    case .updates: SearchField("Search updates", text: Bindable(model.updates).search).frame(width: 220)
                    case .startup: SearchField("Search startup items", text: $model.startupSearch).frame(width: 220)
                    case .commandLineTools: SearchField("Search tools", text: Bindable(model.tools).search).frame(width: 220)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 12)
                // The section's content fades across as the switch's pill slides.
                Group {
                    switch model.section {
                    case .uninstall: uninstall
                    case .updates: AppUpdatesView(model: model.updates)
                    case .startup: StartupItemsView(model: model)
                    case .commandLineTools: CommandLineToolsView(model: model.tools)
                    }
                }
                .id(model.section)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay { emptyState }
        .onChange(of: model.section) { _, section in
            // A check the person stopped starts again only when they ask.
            if section == .commandLineTools && !model.tools.hasLoaded && !model.tools.stopped { Task { await model.tools.load() } }
            if section == .updates && !model.updates.hasLoaded && !model.updates.stopped { Task { await model.updates.load() } }
        }
        .confirmationDialog(quitTitle, isPresented: $confirmsQuit) {
            Button("Quit and Uninstall") { Task { await quitAndUninstall() } }
        } message: {
            Text("Each app asks to save open work before it quits. Everything goes to the Trash, so you can put it back.")
        }
        .confirmationDialog(forceQuitTitle, isPresented: .constant(!didNotQuit.isEmpty)) {
            Button("Force Quit and Uninstall", role: .destructive) { Task { await quitAndUninstall(force: true) } }
            Button("Cancel", role: .cancel) { didNotQuit = [] }
        } message: {
            Text("Force quitting closes it without saving open work.")
        }
        .sheet(isPresented: $showsAccess) { DiskAccessSheet() }
        .sheet(isPresented: Bindable(model.trashed).showsSheet) { TrashedAppsSheet(model: model.trashed) }
    }

    /// An empty or no-match screen, laid over the whole tab with the section row still on top.
    @ViewBuilder
    private var emptyState: some View {
        if model.hasLoaded && model.lastUninstall == nil {
            if model.section == .uninstall && model.visibleApps.isEmpty && !model.search.isEmpty {
                NoMatchView(title: "No apps match “\(model.search)”", detail: "Check the spelling, or look in Startup Items.") {
                    model.search = ""
                }
            } else if model.section == .startup && model.startupItems.isEmpty {
                VStack(spacing: 0) {
                    SymbolTile("power", color: Color(white: 0.45), size: 56)
                    Text("Nothing starts when you log in").font(.system(size: 20, weight: .bold)).padding(.top, 16)
                    Text("No app starts a program when you log in.")
                        .font(.system(size: 13))
                        .foregroundStyle(.primary.opacity(0.7))
                        .padding(.top, 6)
                }
                .centeredInTab()
            } else if model.section == .commandLineTools && model.tools.hasLoaded && model.tools.tools.isEmpty {
                VStack(spacing: 0) {
                    SymbolTile("terminal", color: Color(white: 0.45), size: 56)
                    Text("No command line tools").font(.system(size: 20, weight: .bold)).padding(.top, 16)
                    Text("Nothing installed with Homebrew, npm, pipx or uv.").font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7))
                        .padding(.top, 6)
                }
                .centeredInTab()
            } else if model.section == .commandLineTools && model.tools.visible.isEmpty && !model.tools.search.isEmpty {
                NoMatchView(title: "No tools match “\(model.tools.search)”", detail: "Check the spelling, or look in Uninstall.") {
                    model.tools.search = ""
                }
            } else if model.section == .startup && model.visibleStartupItems.isEmpty && !model.startupSearch.isEmpty {
                NoMatchView(title: "No startup items match “\(model.startupSearch)”", detail: "Check the spelling, or look in Uninstall.") {
                    model.startupSearch = ""
                }
            }
        }
    }

    @ViewBuilder
    private var uninstall: some View {
        if model.isLoading && model.apps.isEmpty {
            AppsLoadingView(model: model)
        } else if model.visibleApps.isEmpty && !model.search.isEmpty {
            // Shown over the whole tab by `emptyState`, so it sits where every other tab's empty screen does.
            Color.clear
        } else {
            // One stack, so the list takes the height and the footer stays at the bottom.
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    AppList(model: model, focusedID: $focusedID)
                    AppPanel(model: model, app: focusedApp) { showsAccess = true }.frame(width: 360)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                footer
            }
        }
    }

    /// The app the panel shows: the one clicked, or else the first one ticked.
    private var focusedApp: InstalledApp? {
        model.apps.first { $0.id == focusedID } ?? model.selectedApps.first
    }

    private var footer: some View {
        let apps = model.selectedApps
        let running = apps.filter(\.isRunning).count
        return BottomBar {
            VStack(alignment: .leading, spacing: 3) {
                Text(apps.isEmpty ? "No apps selected" : "\(apps.count) \(apps.count == 1 ? "app" : "apps") selected").fontWeight(
                    .semibold)
                Text(message ?? (apps.isEmpty ? "Select apps to uninstall them" : "\(Format.bytes(model.selectedBytes)) with their files"))
                    .font(.system(size: 11))
                    .foregroundStyle(message == nil ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(Palette.checkFirst))
                    .lineLimit(1)
                if message == nil, apps.contains(where: { model.chosenLeftovers(of: $0).contains(where: \.needsPassword) }) {
                    Text("macOS asks for your password once, for files outside your home folder").font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.7)).lineLimit(1)
                }
            }
        } trailing: {
            Button("Clear Data Only") { Task { await clearData() } }
                .secondaryActionStyle(large: true)
                .disabled(apps.isEmpty || running > 0 || model.selectedDataBytes == 0 || model.isRemoving)
                .help("Removes the ticked files and keeps the apps, so they start fresh")
            Button(uninstallTitle(apps, running: running)) {
                if running > 0 { confirmsQuit = true } else { Task { await uninstallNow() } }
            }
            .primaryActionStyle()
            .disabled(apps.isEmpty || model.isRemoving)
        }
    }

    private func uninstallTitle(_ apps: [InstalledApp], running: Int) -> String {
        let what = apps.count == 1 ? apps[0].name : "\(apps.count)"
        if apps.isEmpty { return "Uninstall" }
        return running > 0 ? "Quit and Uninstall \(what)" : "Uninstall \(what)"
    }

    private var quitTitle: String {
        let running = model.selectedApps.filter(\.isRunning)
        return running.count == 1 ? "Quit \(running[0].name) and uninstall it?" : "Quit \(running.count) apps and uninstall them?"
    }

    private func quitAndUninstall(force: Bool = false) async {
        didNotQuit = []
        let stillRunning = await model.quitSelected(force: force)
        guard stillRunning.isEmpty else {
            if force {
                message = "\(stillRunning.joined(separator: ", ")) did not quit, so nothing was uninstalled"
            } else {
                didNotQuit = stillRunning
            }
            return
        }
        await uninstallNow()
    }

    private var forceQuitTitle: String {
        didNotQuit.count == 1 ? "\(didNotQuit[0]) did not quit" : "\(didNotQuit.count) apps did not quit"
    }

    private func uninstallNow() async {
        message = nil
        await model.uninstallSelected()
        if let failed = model.lastOutcome?.failed, !failed.isEmpty {
            message = "\(failed.count) could not be removed: \(failed[0].reason)"
        }
    }

    private func clearData() async {
        message = nil
        await model.clearDataSelected()
        if let failed = model.lastOutcome?.failed, !failed.isEmpty {
            message = "\(failed.count) could not be removed: \(failed[0].reason)"
        }
    }
}

/// The installed apps: a select-all header with the total and the sort, then one row per app.
private struct AppList: View {
    let model: AppsModel
    @Binding var focusedID: String?

    var body: some View {
        @Bindable var model = self.model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SelectAllBox(state: selectionState, action: toggleAll) {
                    Text("\(model.apps.count) Apps").font(.system(size: 13, weight: .semibold))
                }
                Text("\(Format.bytes(model.totalBytes)) in total").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                Spacer()
                SortMenu(selection: $model.filter, label: "Show")
                SortMenu(selection: $model.sort)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            TrashedBanner(model: model.trashed)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.visibleApps) { app in
                        AppRow(
                            app: app, bytes: model.uninstallBytes(app), selected: model.selected.contains(app.id),
                            focused: app.id == focusedID, first: app.id == model.visibleApps.first?.id,
                            toggle: { toggle(app) }, focus: { focusedID = app.id })
                    }
                    if model.visibleApps.isEmpty && model.search.isEmpty {
                        Text(model.filterEmptyLine).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7)).padding(.top, 40)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .onChange(of: model.filter) { _, filter in
            if filter == .outdated && !model.updates.hasLoaded && !model.updates.isLoading { Task { await model.updates.load() } }
        }
    }

    /// Apps the app may remove: never one left to its maker's own uninstaller.
    private var removable: [InstalledApp] { model.apps.filter { !$0.vendorOnly } }

    private var selectionState: SelectAllBox<Text>.State {
        model.selected.isEmpty ? .none : model.selected.count == removable.count ? .all : .some
    }

    private func toggleAll() {
        model.selected = selectionState == .all ? [] : Set(removable.map(\.id))
    }

    private func toggle(_ app: InstalledApp) {
        focusedID = app.id
        guard !app.vendorOnly else { return }
        if model.selected.contains(app.id) { model.selected.remove(app.id) } else { model.selected.insert(app.id) }
    }
}

struct AppRow: View {
    let app: InstalledApp
    /// What uninstalling it frees.
    let bytes: Int64
    let selected: Bool
    let focused: Bool
    let first: Bool
    let toggle: () -> Void
    let focus: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(app.name, isOn: Binding(get: { selected }, set: { _ in toggle() })).toggleStyle(.boardCheckboxBoxOnly)
                .disabled(app.vendorOnly)
                .help(app.vendorOnly ? "Remove it with its maker’s own uninstaller" : "")
            Image(nsImage: FileIcon.of(app.url.path)).resizable().frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if app.isRunning { StatusBadge("Running", color: Palette.safe) }
                }
                Text(app.lastOpenedText)
                    .font(.system(size: 11))
                    .foregroundStyle(app.isStale ? AnyShapeStyle(Palette.checkFirst) : AnyShapeStyle(.primary.opacity(0.7)))
            }
            Spacer(minLength: 12)
            Text(Format.bytes(bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .rowDivider(!first && !focused)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: focus)
    }
}

extension InstalledApp {
    var isStale: Bool { lastUsed.map { Date().timeIntervalSince($0) > 180 * 86_400 } ?? false }

    var lastOpenedText: String {
        guard let lastUsed else { return "Never opened" }
        return "Last opened \(Format.relative(lastUsed))"
    }
}
