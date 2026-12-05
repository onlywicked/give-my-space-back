import AppInventory
import AppKit
import DesignSystem
import SwiftUI

/// What starts when you log in: one row per item with its state, the focused item's files, and Remove.
struct StartupItemsView: View {
    let model: AppsModel
    @State private var focusedID: String?
    @State private var problem: String?

    private var focusedLogin: BackgroundItems.LoginItem? {
        model.visibleLoginItems.first { $0.id == focusedID }
    }

    private var focused: StartupItem? {
        guard focusedLogin == nil else { return nil }
        return model.visibleStartupItems.first { $0.id == focusedID } ?? model.visibleStartupItems.first
    }

    var body: some View {
        if model.visibleStartupItems.isEmpty && model.visibleLoginItems.isEmpty && !model.isLoading {
            // AppsView shows the empty or no-match screen over the whole tab.
            Color.clear
        } else {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    list
                    if let focusedLogin {
                        LoginItemPanel(item: focusedLogin).frame(width: 360)
                    } else if let focused {
                        StartupPanel(item: focused) { on in
                            Task { problem = await model.setEnabled(focused, on) }
                        }
                        .frame(width: 360)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                footer
            }
        }
    }

    private var list: some View {
        @Bindable var model = self.model
        let shown = model.visibleStartupItems
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                SelectAllBox(state: selectionState, action: toggleAll) {
                    let count = model.startupItems.count + model.loginItems.count
                    Text("\(count) \(count == 1 ? "item" : "items")").font(.system(size: 13, weight: .semibold))
                }
                let running = model.startupItems.filter(\.isRunning).count
                if running > 0 {
                    Text("\(running) running").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                }
                Spacer()
                SortMenu(selection: $model.startupSort)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let logins = model.visibleLoginItems
                    if !logins.isEmpty {
                        sectionTitle("Login items", count: logins.count, first: true)
                        ForEach(Array(logins.enumerated()), id: \.element.id) { index, item in
                            LoginItemRow(item: item, focused: item.id == focusedLogin?.id, first: index == 0) { focusedID = item.id }
                        }
                    }
                    ForEach([false, true], id: \.self) { everyone in
                        let items = shown.filter { $0.forEveryone == everyone }
                        if !items.isEmpty {
                            sectionTitle(
                                everyone ? "For everyone on this Mac" : "Yours", count: items.count,
                                first: !everyone && model.visibleLoginItems.isEmpty)
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                StartupRow(
                                    item: item, selected: model.selectedStartup.contains(item.id), focused: item.id == focused?.id,
                                    first: index == 0, toggle: { toggle(item) }, focus: { focusedID = item.id })
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }

    private func sectionTitle(_ title: String, count: Int, first: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text("\(count) \(count == 1 ? "item" : "items")").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
        }
        .padding(.horizontal, 8)
        .padding(.top, first ? 4 : 14)
        .padding(.bottom, 6)
    }

    private var footer: some View {
        let count = model.selectedStartup.count
        return BottomBar {
            VStack(alignment: .leading, spacing: 3) {
                Text(count == 0 ? "No items selected" : "\(count) \(count == 1 ? "item" : "items") selected").fontWeight(.semibold)
                Text(problem ?? footerLine(count))
                    .font(.system(size: 11))
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(Palette.checkFirst))
                    .lineLimit(1)
            }
        } trailing: {
            Button(count == 0 ? "Remove" : "Remove \(count) \(count == 1 ? "Item" : "Items")") {
                Task { problem = await model.removeSelectedStartup() }
            }
            .primaryActionStyle()
            .disabled(count == 0)
        }
    }

    private func footerLine(_ count: Int) -> String {
        guard count > 0 else { return "Tick items to stop them starting at login" }
        let shared = model.startupItems.contains { model.selectedStartup.contains($0.id) && $0.forEveryone }
        let stop = count == 1 ? "It stops starting at login" : "They stop starting at login"
        return shared ? "\(stop). macOS asks for your password once." : stop
    }

    private var selectionState: SelectAllBox<Text>.State {
        let count = model.selectedStartup.count
        return count == 0 ? .none : count == model.startupItems.count ? .all : .some
    }

    private func toggleAll() {
        model.selectedStartup = selectionState == .all ? [] : Set(model.startupItems.map(\.id))
    }

    private func toggle(_ item: StartupItem) {
        if model.selectedStartup.contains(item.id) { model.selectedStartup.remove(item.id) } else { model.selectedStartup.insert(item.id) }
        focusedID = item.id
    }
}

private struct StartupRow: View {
    let item: StartupItem
    let selected: Bool
    let focused: Bool
    let first: Bool
    let toggle: () -> Void
    let focus: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(item.label, isOn: Binding(get: { selected }, set: { _ in toggle() })).toggleStyle(.boardCheckboxBoxOnly)
            StartupIcon(item: item, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(item.summary).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            if item.isProblem {
                StatusBadge("Broken", color: Palette.checkFirst)
            } else if item.isDisabled {
                StatusBadge("Disabled", color: .secondary)
            } else if item.isRunning {
                StatusBadge("Running", color: Palette.safe)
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

/// The focused item: what is wrong with it, if anything, and its two files.
private struct StartupPanel: View {
    let item: StartupItem
    /// Turns it off, or back on.
    let setEnabled: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                StartupIcon(item: item, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: 15, weight: .bold)).lineLimit(2)
                    if item.isProblem {
                        Text("Broken").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.checkFirst)
                    } else if item.isDisabled {
                        Text("Disabled").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.7))
                    } else if item.isRunning {
                        Text("Running").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.safe)
                    }
                }
            }
            if item.isProblem {
                Text(
                    item.program == nil
                        ? "This file starts nothing. An app left it behind, so it is safe to remove."
                        : item.appName.map { "\($0) was removed, but this helper still tries to start every time you log in." }
                            ?? "The program it starts is gone, but it still tries to start every time you log in."
                )
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            } else if let note = item.panelNote {
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            Text("Files").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.7)).padding(.top, 18).padding(
                .bottom, 6)
            file(item.plist.path, note: item.isDaemon ? "Starts it when the Mac starts" : "Starts it at login")
            if let program = item.program {
                file(program, note: item.isBroken ? "The program it points to, now missing" : "The program it starts")
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if !item.isProblem, !item.label.hasPrefix("com.apple.") {
                    Button(item.isDisabled ? "Enable" : "Disable") { setEnabled(item.isDisabled) }.secondaryActionStyle()
                }
                Button("Show in Finder") { revealInFinder([item.plist.path]) }.secondaryActionStyle()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private func file(_ path: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(displayPath(path)).font(.system(size: 11, design: .monospaced)).lineLimit(2).truncationMode(.middle)
            Text(note).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7))
        }
        .padding(.vertical, 5)
    }
}

/// The app an item belongs to, by its icon, or a symbol when it belongs to no app or something is wrong.
private struct StartupIcon: View {
    let item: StartupItem
    let size: CGFloat

    var body: some View {
        if !item.isProblem, let bundle = item.appBundle, FileManager.default.fileExists(atPath: bundle) {
            Image(nsImage: FileIcon.of(bundle)).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            SymbolTile(
                item.isProblem ? "exclamationmark.triangle.fill" : "power", color: item.isProblem ? Palette.checkFirst : Color(white: 0.45),
                size: size)
        }
    }
}

extension StartupItem {
    /// It starts nothing, or what it starts is gone.
    var isProblem: Bool { isBroken || program == nil }

    /// The app it belongs to: the bundle its program sits in, or else the installed app whose bundle id begins its
    /// label, as with a privileged helper like `com.crystalidea.macsfancontrol.smcwrite`.
    var appBundle: String? {
        if let program, let range = program.range(of: ".app/") { return String(program[..<range.lowerBound]) + ".app" }
        return Self.appForLabel(label)
    }

    /// The name of the app it belongs to.
    var appName: String? {
        appBundle.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }
    }

    /// The label tells two items of one app apart, so it is the second line, unless something is wrong.
    var summary: String {
        guard let program else { return "Starts nothing" }
        if isBroken { return "Its program is gone" }
        if let lastExitStatus { return "Stopped with error \(lastExitStatus)" }
        // When the label is already the name, the program it starts says more.
        return name == label ? displayPath(program) : label
    }

    /// A readable name: the app it belongs to, or its program's name in words, or the label.
    var name: String {
        if let appName { return appName }
        if let developer { return developer }
        // A system tool like /usr/bin/open only starts something else; its name says nothing.
        guard let program, !program.hasPrefix("/usr/bin/"), !program.hasPrefix("/bin/"),
            let file = program.split(separator: "/").last, !file.contains(".")
        else { return label }
        return Self.words(String(file))
    }

    /// Who starts it and when, or that it is turned off.
    var panelNote: String? {
        if isDisabled { return "It is turned off, so it does not start until you enable it." }
        let who = developer ?? appName
        let when = isDaemon ? "starts this when the Mac starts" : "starts this every time you log in"
        return who.map { "\($0) \(when)." }
    }

    @MainActor private static var labelApps: [String: String?] = [:]

    /// The installed app whose bundle id is the longest start of the label, looked up once per label.
    static func appForLabel(_ label: String) -> String? {
        MainActor.assumeIsolated {
            if let known = labelApps[label] { return known }
            let parts = label.split(separator: ".")
            var found: String?
            for count in stride(from: parts.count, through: 2, by: -1) {
                let id = parts.prefix(count).joined(separator: ".")
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    found = url.path
                    break
                }
            }
            labelApps[label] = found
            return found
        }
    }

    /// "GoogleUpdater" as "Google Updater", "ollama" as "Ollama".
    static func words(_ name: String) -> String {
        var result = ""
        for (index, character) in name.enumerated() {
            let previous = index > 0 ? name[name.index(name.startIndex, offsetBy: index - 1)] : nil
            if character.isUppercase, let previous, previous.isLowercase { result.append(" ") }
            result.append(index == 0 ? Character(character.uppercased()) : character)
        }
        return result
    }
}
