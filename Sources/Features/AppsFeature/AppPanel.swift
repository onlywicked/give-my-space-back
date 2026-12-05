import AppInventory
import AppKit
import DesignSystem
import SwiftUI

/// The focused app: who made it, and every file that goes with it, each with its own checkbox.
struct AppPanel: View {
    let model: AppsModel
    let app: InstalledApp?
    let onAllowAccess: () -> Void
    @State private var maker: String?

    var body: some View {
        Group {
            if let app {
                VStack(alignment: .leading, spacing: 0) {
                    header(app)
                    Text("What goes with it")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.7))
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                    ScrollView {
                        VStack(spacing: 0) {
                            FileRow(path: app.url.path, note: "The app", status: .auto, bytes: app.appBytes, toggle: nil)
                            ForEach(app.leftovers) { leftover in
                                FileRow(
                                    path: leftover.url.path, note: leftover.label, status: status(of: leftover, in: app),
                                    bytes: leftover.bytes, needsPassword: leftover.needsPassword, evidence: leftover.evidence,
                                    toggle: app.sharesBundleID
                                        ? nil : Binding(get: { model.isChosen(leftover) }, set: { _ in model.toggle(leftover) }))
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    notes(app)
                }
                .padding(18)
            } else {
                Text("Pick an app to see what goes with it")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private func header(_ app: InstalledApp) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: FileIcon.of(app.url.path)).resizable().frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 15, weight: .bold))
                if let maker { Text(maker).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)) }
                if !app.version.isEmpty {
                    Text("Version \(app.version)").font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7))
                }
            }
        }
        // Read from the signature off the main thread, once per app shown.
        .task(id: app.id) {
            let url = app.url
            maker = await Task.detached { AppInventory.maker(of: url) }.value
        }
    }

    @ViewBuilder
    private func notes(_ app: InstalledApp) -> some View {
        if let uninstaller = app.ownUninstaller {
            NoteCapsule(
                symbol: "exclamationmark.triangle.fill",
                text: "It comes with its own uninstaller. Use it to remove the parts only it knows about.",
                action: ("Open Uninstaller", { NSWorkspace.shared.openApplication(at: uninstaller, configuration: .init()) }))
        }
        ForEach(app.advisories, id: \.self) { NoteCapsule(symbol: "exclamationmark.triangle.fill", text: $0) }
        if app.sharesBundleID {
            NoteCapsule(symbol: "info.circle", text: "Another copy of \(app.name) uses these files, so they stay")
        }
        if app.needsDiskAccess {
            let places = app.lockedPlaces
            NoteCapsule(
                symbol: "lock.fill",
                text: places == 1 ? "1 place needs Disk Access to check" : "\(places) places need Disk Access to check",
                action: ("Allow…", onAllowAccess))
        }
    }

    private func status(of leftover: Leftover, in app: InstalledApp) -> FileRow.Status {
        app.sharesBundleID ? .kept : leftover.checkFirst ? .review : .auto
    }
}

/// One file: checkbox, where it is and what it is, whether it goes on its own, and its size.
struct FileRow: View {
    enum Status {
        case auto, review, kept

        var title: String {
            switch self {
            case .auto: "Auto"
            case .review: "Review"
            case .kept: "Kept"
            }
        }

        var color: Color {
            switch self {
            case .auto: Palette.safe
            case .review: Palette.checkFirst
            case .kept: .secondary
            }
        }
    }

    let path: String
    let note: String
    let status: Status
    let bytes: Int64
    var needsPassword = false
    var evidence: String?
    let toggle: Binding<Bool>?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let toggle {
                Toggle(displayPath(path), isOn: toggle).toggleStyle(.boardCheckboxBoxOnly)
            } else {
                // The app itself always goes, and kept files never do: the box shows that and cannot change.
                Toggle(displayPath(path), isOn: .constant(status != .kept)).toggleStyle(.boardCheckboxBoxOnly).disabled(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(displayPath(path)).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    if needsPassword {
                        Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.primary.opacity(0.7))
                            .help("Needs your password").accessibilityLabel("Needs your password")
                    }
                }
                Text(note).font(.system(size: 10)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(status.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(status.color)
            Text(Format.bytes(bytes)).font(.system(size: 11, weight: .semibold)).monospacedDigit().frame(width: 58, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .help(evidence ?? "")
        .contextMenu { Button("Show in Finder") { revealInFinder([path]) } }
    }
}

/// A one-line note in a glass capsule, with an optional action.
private struct NoteCapsule: View {
    let symbol: String
    let text: String
    var action: (String, () -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Palette.warning).accessibilityHidden(true)
            Text(text).foregroundStyle(.primary.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            if let action { Button(action.0, action: action.1).buttonStyle(.link) }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.07)))
        .padding(.top, 10)
    }
}

extension Leftover {
    /// What the file is, from the leftovers file, and how it was tied to the app.
    var label: String {
        if match == .groupContainer { return "Shared with the maker’s other apps" }
        if match == .sameMaker { return "Plug-in signed by the same maker" }
        if match == .browserProfile { return "Bookmarks, passwords, history" }
        if match == .receipt { return checkFirst ? "Install record; it also lists files outside the app" : "Install record" }
        // Named in the leftovers file; anything else by the folder it sits in.
        let what = kind ?? url.deletingLastPathComponent().lastPathComponent
        switch match {
        case .name: return "\(what), by name only; another app could use it"
        case .embedded: return "\(what), for a helper inside the app"
        default: return what
        }
    }

    /// Why it is tied to the app, and so how sure that is: shown when the pointer rests on it.
    var evidence: String {
        let why: String =
            switch match {
            case .bundleID: "its name is the app’s bundle id"
            case .name: "its name is the app’s name"
            case .groupContainer: "it is a group the app’s signature declares"
            case .receipt: "the installer’s record lists the app"
            case .embedded: "its name is the bundle id of a helper inside the app"
            case .sameMaker: "the same developer team signed it and the app"
            case .browserProfile: "it is this browser’s profiles folder"
            case .homebrew: "Homebrew lists it for the app’s cask"
            case .knownPlace: "it is a place this app is known to keep files"
            case .browserBridge: "its program is inside the app"
            }
        return "Matched because \(why). " + (checkFirst ? "Review: look before it goes." : "Auto: it goes with the app.")
    }
}
