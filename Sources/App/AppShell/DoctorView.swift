import AppInventory
import AppKit
import CleanEngine
import CleanFeature
import DesignSystem
import Platform
public import SwiftUI

/// Doctor: what on this Mac needs a look, what works as expected, and a copy for a bug report.
public struct DoctorView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow
    @State private var report: Doctor.Report?
    @State private var showsAccess = false
    @State private var copied = false

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Doctor").font(.system(size: 26, weight: .bold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.7)).padding(.top, 4)
                if let report {
                    if !report.issues.isEmpty {
                        card {
                            ForEach(Array(report.issues.enumerated()), id: \.offset) { index, issue in issueRow(issue).rowDivider(index > 0)
                            }
                        }
                        .padding(.top, 16)
                    }
                    Text("Working as expected").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary.opacity(0.7))
                        .padding(.top, 22).padding(.bottom, 8)
                    card {
                        ForEach(Array(report.fine.enumerated()), id: \.offset) { index, line in
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.safe)
                                Text(line).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.85))
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .rowDivider(index > 0)
                        }
                    }
                }
            }
            .padding(28)
        }
        .frame(width: 640, height: 600)
        .windowTint(.clean)
        .toolbar {
            Button(copied ? "Copied" : "Copy Report", action: copy).disabled(report == nil)
            Button("Check Again") { Task { await check() } }
        }
        .task { await check() }
        .sheet(isPresented: $showsAccess) { DiskAccessSheet() }
    }

    private var subtitle: String {
        guard let report else { return "Checking…" }
        let count = report.issues.count
        let lead = count == 0 ? "Nothing to look at." : "\(count) \(count == 1 ? "thing" : "things") to look at."
        return lead + " Copy Report gives a text version for a bug report, with no file names or paths."
    }

    private func issueRow(_ issue: Doctor.Issue) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 13))
                .foregroundStyle(issue.severe ? Color.red : Palette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title).font(.system(size: 13, weight: .semibold))
                Text(issue.detail).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75))
            }
            Spacer(minLength: 12)
            if let action = issue.action { Button(title(of: action)) { perform(action) }.secondaryActionStyle() }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0, content: content)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private func title(of action: Doctor.Action) -> String {
        switch action {
        case .openClean: "Open Clean"
        case .showTrash: "Show Trash"
        case .allowDiskAccess: "Allow…"
        case .openRules: "Open Rules"
        }
    }

    private func perform(_ action: Doctor.Action) {
        switch action {
        case .openClean, .openRules:
            app.tab = action == .openClean ? .clean : .rules
            openWindow(id: "main")
        case .showTrash:
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        case .allowDiskAccess:
            showsAccess = true
        }
    }

    private func copy() {
        guard let report else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.markdown(version: version), forType: .string)
        copied = true
    }

    /// Reads everything off the main thread: the Trash and the rules can take a moment.
    private func check() async {
        copied = false
        let config = app.clean.config
        let access = DiskAccess.probeFullDiskAccess()
        let input = await Task.detached { () -> Doctor.Input in
            let home = config.home
            let disk = DiskSpace.current()
            let trash = home.appendingPathComponent(".Trash")
            let rules = config.loadRules()
            return Doctor.Input(
                totalBytes: disk.total, freeBytes: disk.free,
                trashBytes: access ? Sizer.allocatedBytes(of: trash) : nil, fullDiskAccess: access,
                uptimeDays: Int(ProcessInfo.processInfo.systemUptime / 86_400), logEntries: OperationsLog(home: home).entryCount(),
                rulesLoaded: rules.rules.count, rulesBroken: rules.errors.count,
                neverCleanItems: (try? ProtectedItems.load(from: config.protectedURL, home: home))?.entries.count,
                leftoversProblem: LeftoverLocations.loadError)
        }.value
        report = Doctor.report(input, bytes: Format.bytes)
    }
}

/// Help > Doctor, which opens the Doctor window.
public struct DoctorCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some Commands {
        CommandGroup(before: .help) {
            Button("Doctor") { openWindow(id: "doctor") }
        }
    }
}
