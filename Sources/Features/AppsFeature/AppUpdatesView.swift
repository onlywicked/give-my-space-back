import AppInventory
import AppKit
import DesignSystem
import SwiftUI

/// Apps with a newer version: Homebrew ones tick and update together; apps with their own updater open to update.
struct AppUpdatesView: View {
    let model: AppUpdatesModel
    @State private var focusedID: String?
    @State private var problem: String?

    private var focused: AppUpdate? { model.visible.first { $0.id == focusedID } ?? model.visible.first }

    var body: some View {
        if model.isLoading && model.updates.isEmpty {
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("Asking Homebrew and each app’s update feed").font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7))
                Button("Stop") { model.stop() }.secondaryActionStyle().keyboardShortcut(.cancelAction).padding(.top, 8)
            }
            .centeredInTab()
        } else if model.stopped && model.updates.isEmpty {
            StoppedView(title: "Update check stopped", button: "Check Again") { Task { await model.load() } }
        } else if model.updates.isEmpty {
            VStack(spacing: 0) {
                SymbolTile("checkmark", color: Palette.safe, size: 56)
                Text("Your apps are up to date").font(.system(size: 20, weight: .bold)).padding(.top, 16)
                Text("Homebrew and the apps’ own update feeds have nothing newer.").font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.7)).padding(.top, 6)
            }
            .centeredInTab()
        } else if model.visible.isEmpty {
            NoMatchView(title: "No updates match “\(model.search)”", detail: "Check the spelling, or look in Uninstall.") {
                model.search = ""
            }
        } else {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    list
                    if let focused { UpdatePanel(update: focused) { model.skip(focused) }.frame(width: 360) }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                footer
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SelectAllBox(state: selectionState, action: toggleAll) {
                    Text("\(model.updates.count) \(model.updates.count == 1 ? "update" : "updates")").font(
                        .system(size: 13, weight: .semibold))
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.visible.enumerated()), id: \.element.id) { index, update in
                        UpdateRow(
                            update: update, selectable: model.canSelect(update), selected: model.selected.contains(update.id),
                            focused: update.id == focused?.id, first: index == 0,
                            toggle: {
                                model.toggle(update)
                                focusedID = update.id
                            }, focus: { focusedID = update.id })
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var footer: some View {
        let count = model.selected.count
        return BottomBar {
            VStack(alignment: .leading, spacing: 3) {
                Text(count == 0 ? "No apps selected" : "\(count) \(count == 1 ? "app" : "apps") selected").fontWeight(.semibold)
                Text(problem ?? (count == 0 ? "Tick Homebrew apps to update them" : "Homebrew updates them, one after another"))
                    .font(.system(size: 11))
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(Palette.checkFirst))
                    .lineLimit(1)
            }
        } trailing: {
            Button(model.isUpdating ? "Updating…" : count == 0 ? "Update" : "Update \(count) \(count == 1 ? "App" : "Apps")") {
                Task { problem = await model.updateSelected() }
            }
            .primaryActionStyle()
            .disabled(count == 0 || model.isUpdating)
        }
    }

    private var selectable: [AppUpdate] { model.updates.filter(model.canSelect) }

    private var selectionState: SelectAllBox<Text>.State {
        let count = model.selected.count
        return count == 0 ? .none : count == selectable.count ? .all : .some
    }

    private func toggleAll() { model.selected = selectionState == .all ? [] : Set(selectable.map(\.id)) }
}

private struct UpdateRow: View {
    let update: AppUpdate
    let selectable: Bool
    let selected: Bool
    let focused: Bool
    let first: Bool
    let toggle: () -> Void
    let focus: () -> Void

    private var sourceLabel: String {
        switch update.source {
        case .homebrew: "Homebrew"
        case .updatesItself: "Updates itself"
        case .appStore: "App Store"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if selectable {
                Toggle(update.name, isOn: Binding(get: { selected }, set: { _ in toggle() })).toggleStyle(.boardCheckboxBoxOnly)
            } else {
                Color.clear.frame(width: 15, height: 15)
            }
            Image(nsImage: FileIcon.of(update.app.path)).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(update.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(update.installed) → \(update.latest)").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
                    .monospacedDigit()
            }
            Spacer(minLength: 12)
            Text(sourceLabel).font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.1)))
            if !selectable {
                Button(update.storePage == nil ? "Open" : "Open App Store") {
                    if let page = update.storePage {
                        NSWorkspace.shared.open(page)
                    } else {
                        NSWorkspace.shared.openApplication(at: update.app, configuration: .init())
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .rowDivider(!first && !focused)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: focus)
    }
}

/// The focused update: how it is installed, and Skip This Version.
private struct UpdatePanel: View {
    let update: AppUpdate
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(update.name).font(.system(size: 15, weight: .bold))
            Text(how).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Skip This Version", action: skip).secondaryActionStyle()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.18)))
    }

    private var how: String {
        switch update.source {
        case .homebrew:
            "Homebrew downloads it, checks it, and puts it in place of the installed copy. Quit \(update.name) first."
        case .updatesItself:
            "\(update.name) installs its own updates. Open it and it offers this version, or look for Check for Updates in its menu."
        case .appStore:
            "The App Store updates \(update.name). Open App Store shows its page with Update."
        }
    }
}

extension AppUpdate {
    /// The App Store page that updates it, for an App Store app.
    var storePage: URL? { if case .appStore(let page) = source { page } else { nil } }
}
