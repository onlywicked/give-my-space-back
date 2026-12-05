import AppKit
public import SwiftUI

/// Opens Privacy & Security › Full Disk Access in System Settings.
@MainActor
public func openFullDiskAccessSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
        NSWorkspace.shared.open(url)
    }
}

/// A quiet note that some places were skipped because the app has no Disk Access.
public struct DiskAccessNote: View {
    let message: String
    let action: () -> Void

    /// `message` is one line, like "Private folders are skipped until you allow Disk Access".
    public init(_ message: String, action: @escaping () -> Void) {
        self.message = message
        self.action = action
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.warning)
                .accessibilityHidden(true)
            Text(message).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.82)).lineLimit(1)
            Button(action: action) {
                Text("Allow…")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.primary.opacity(0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Allow Disk Access")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 40)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Pill().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .fixedSize()
    }
}

/// Explains Full Disk Access and opens System Settings. Shown as a sheet.
public struct DiskAccessSheet: View {
    @Environment(\.dismiss) private var dismiss

    public init() {}

    private let skipped = [
        ("Other apps’ data", "Containers and Group Containers"),
        ("Mail, Messages and Safari", "Kept by those apps"),
        ("Desktop, Documents and Downloads", "Your own files"),
        ("iCloud Drive and OneDrive", "Never read: files may be online only"),
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                    .frame(width: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allow Disk Access to check every place").font(.headline)
                    Text(
                        "macOS protects some folders. Without Disk Access, GiveMySpaceBack never opens them, so macOS never interrupts you about each one. They are only left out of scans and sizes."
                    )
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            GroupedSection {
                ForEach(Array(skipped.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    HStack {
                        Text(item.0)
                        Spacer()
                        Text(item.1).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Open Privacy & Security › Full Disk Access.")
                Text("2. Turn on GiveMySpaceBack. It checks again when you come back.")
            }
            .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Not Now") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Open System Settings") {
                    openFullDiskAccessSettings()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}
