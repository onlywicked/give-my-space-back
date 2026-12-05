import DesignSystem
import DiskUsage
import SwiftUI

/// The tab before results: a first-launch welcome, the disk after a scan, or a scan in progress.
struct ReadyView: View {
    let model: CleanModel
    let copy: FlowCopy
    @Environment(\.hasFullDiskAccess) private var hasFullDiskAccess
    @State private var disk = DiskSpace.current()
    @State private var dialog: Dialog?
    @State private var scansOnceAllowed = false

    /// The two glass dialogs of the first scan: whether to scan the whole disk, then how to allow it.
    enum Dialog { case scope, access }

    var body: some View {
        VStack(spacing: 0) {
            if model.phase == .scanning {
                if copy.byTool { AIScanProgress(model: model) } else { ScanProgress(model: model).centeredInTab() }
            } else if model.lastScan == nil {
                welcome
            } else {
                diskAfterScan.centeredInTab()
            }
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.checkFirst)
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            disk = DiskSpace.current(maxAge: 0)
            model.measureStorageIfStale()
        }
        .onChange(of: hasFullDiskAccess) { _, allowed in
            guard allowed, scansOnceAllowed else { return }
            scansOnceAllowed = false
            scan()
        }
        .overlay {
            switch dialog {
            case .scope:
                GlassDialog(
                    title: "Scan your whole disk?",
                    message: "Full Disk Access lets the scan include Documents, Desktop and other apps’ data.",
                    primary: ("Allow Full Disk Access", { show(.access) }),
                    secondary: (
                        "Scan My User Folder Only",
                        {
                            show(nil)
                            scan()
                        }
                    ))
            case .access:
                GlassDialog(
                    title: "Allow Full Disk Access",
                    message: "In System Settings, turn on GiveMySpaceBack under Full Disk Access, then come back here.",
                    primary: (
                        "Open System Settings",
                        {
                            scansOnceAllowed = true
                            show(nil)
                            openFullDiskAccessSettings()
                        }
                    ),
                    secondary: ("Not Now", { show(nil) }))
            case nil:
                EmptyView()
            }
        }
    }

    private func show(_ next: Dialog?) {
        withAnimation(.easeOut(duration: 0.18)) { dialog = next }
    }

    /// First launch: nothing is known about the disk yet, so the screen only says what a scan looks for.
    private var welcome: some View {
        StartScreen(copy.headline, line: copy.intro, button: copy.scanButton, action: startFirstScan)
    }

    /// After a scan: the free space, what uses the rest, and the next scan.
    private var diskAfterScan: some View {
        VStack(spacing: 0) {
            HeroSize(caption: "Macintosh HD", value: Format.bytes(disk.free), suffix: "free of \(Format.bytes(disk.total))")
            Group {
                if let breakdown = model.storage {
                    let segments = breakdown.parts.map {
                        StorageSegment(label: StorageColors.label($0.kind), bytes: $0.bytes, color: StorageColors.color($0.kind))
                    }
                    StorageBar(segments: segments, total: breakdown.total, height: 12)
                    StorageLegend(items: segments, free: nil, showsSizes: false).padding(.top, 14)
                } else {
                    StorageBar(
                        segments: [StorageSegment(label: "Used", bytes: disk.used, color: StorageColors.color(.other))],
                        total: disk.total, height: 12)
                    if model.isMeasuringStorage {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Working out what uses the space")
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.7))
                        .padding(.top, 14)
                    }
                }
            }
            .frame(width: 720)
            .padding(.top, 28)
            Button("Scan Again") { scan() }
                .primaryActionStyle()
                .keyboardShortcut(.defaultAction)
                .padding(.top, 46)
            if let lastScan = model.lastScan {
                Text(
                    model.lastFoundBytes > 0
                        ? "Last scan found \(Format.bytes(model.lastFoundBytes)) \(Format.relative(lastScan))"
                        : "Last scanned \(Format.relative(lastScan))"
                )
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.top, 16)
            }
        }
    }

    /// The first scan asks whether to include the whole disk, unless the app can already read it.
    private func startFirstScan() {
        if hasFullDiskAccess { scan() } else { show(.scope) }
    }

    private func scan() {
        Task { await model.scan() }
    }
}

/// A large size with what it means: a small caption above, the number, and a quieter suffix on its baseline.
struct HeroSize: View {
    let caption: String
    let value: String
    let suffix: String

    var body: some View {
        VStack(spacing: 6) {
            if !caption.isEmpty {
                Text(caption).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary.opacity(0.7))
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(value)
                    .font(.system(size: 72, weight: .bold))
                    .tracking(-2)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if !suffix.isEmpty {
                    Text(suffix).font(.system(size: 24, weight: .medium)).foregroundStyle(.primary.opacity(0.7))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A running scan: what it has found so far, how far it has got, which check is running, and Stop.
struct ScanProgress: View {
    let model: CleanModel

    var body: some View {
        let done = model.steps.filter { $0.state == .done }.count
        let running = model.steps.first { $0.state == .running }
        VStack(spacing: 0) {
            HeroSize(caption: "Found so far", value: Format.bytes(model.foundBytes), suffix: "")
            ProgressLine(
                fraction: Double(done) / Double(max(model.steps.count, 1)),
                colors: [StorageColors.color(.projects), StorageColors.color(.library)]
            )
            .frame(width: 420)
            .padding(.top, 30)
            Text(running.map { "Checking \($0.title)" } ?? "Checking")
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.7))
                .lineLimit(1)
                .padding(.top, 14)
            Button("Stop") { model.cancel() }
                .secondaryActionStyle()
                .keyboardShortcut(.cancelAction)
                .padding(.top, 30)
        }
    }
}
