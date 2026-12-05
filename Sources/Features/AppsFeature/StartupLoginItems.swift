import AppInventory
import AppKit
import DesignSystem
import SwiftUI

/// An app's login item: no checkbox, because only System Settings may switch it.
struct LoginItemRow: View {
    let item: BackgroundItems.LoginItem
    let focused: Bool
    let first: Bool
    let focus: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            // Keeps the icon in line with the rows that have a checkbox.
            Color.clear.frame(width: 15, height: 15)
            LoginItemIcon(item: item, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(item.developer ?? item.appName.map { "Part of \($0)" } ?? "Login item")
                    .font(.system(size: 11)).foregroundStyle(.primary.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 12)
            StatusBadge(item.isOn ? "On" : "Off", color: item.isOn ? Palette.safe : .secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
        .rowDivider(!first && !focused)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(focused ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: focus)
    }
}

/// The focused login item: what it does, and where to switch it.
struct LoginItemPanel: View {
    let item: BackgroundItems.LoginItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                LoginItemIcon(item: item, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: 15, weight: .bold)).lineLimit(2)
                    Text(item.isOn ? "On" : "Off").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(item.isOn ? AnyShapeStyle(Palette.safe) : AnyShapeStyle(.primary.opacity(0.7)))
                }
            }
            Text(
                item.isOn
                    ? "It opens every time you log in. Only System Settings can turn it off."
                    : "It is turned off, so it does not open when you log in."
            )
            .font(.system(size: 13))
            .foregroundStyle(.primary.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
            Spacer(minLength: 0)
            Button("Open Login Items Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            .secondaryActionStyle()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

/// The icon of the app the login item belongs to, or a symbol when that app is not found.
private struct LoginItemIcon: View {
    let item: BackgroundItems.LoginItem
    let size: CGFloat

    var body: some View {
        if let app = item.appPath {
            Image(nsImage: FileIcon.of(app)).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            SymbolTile("person.crop.circle.badge.checkmark", color: Color(red: 0.25, green: 0.52, blue: 0.96), size: size)
        }
    }
}

extension BackgroundItems.LoginItem {
    /// The app it belongs to: the outermost app around the login item, which is often a helper app inside it.
    var appPath: String? {
        guard let id = bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let path = url.path
        if let range = path.range(of: ".app/") { return String(path[..<range.lowerBound]) + ".app" }
        return path
    }

    var appName: String? {
        appPath.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }
    }
}
