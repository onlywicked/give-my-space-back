import AppKit
import CleanEngine
import DesignSystem
public import RuleFormat
import SwiftUI

/// A rule's items an app is using right now: kept by the scan until that app quits.
public struct InUseItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let category: RuleCategory
    public let bytes: Int64
    /// The running apps that hold it, by bundle id, and the name to show for the first.
    public let appIDs: [String]
    public let appName: String
}

extension CleanModel {
    /// Rules whose items were kept only because their app is running, largest first.
    public var inUse: [InUseItem] {
        let running = NSWorkspace.shared.runningApplications
        let byRule = Dictionary(grouping: kept.filter { $0.keptReason == .appRunning }, by: \.ruleID)
        return byRule.compactMap { ruleID, items -> InUseItem? in
            guard let rule = rules.first(where: { $0.rule.id == ruleID })?.rule else { return nil }
            let ids = rule.keepIf.compactMap { guardSpec -> String? in
                if case .appRunning(let id) = guardSpec { return id }
                return nil
            }
            let holders = running.filter { app in app.bundleIdentifier.map(ids.contains) ?? false }
            guard let first = holders.first, let name = first.localizedName else { return nil }
            return InUseItem(
                id: ruleID, name: rule.name, category: rule.category, bytes: items.reduce(0) { $0 + $1.bytes },
                appIDs: holders.compactMap(\.bundleIdentifier), appName: name)
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// Asks the app to quit, waits up to ten seconds, and scans again once it has. Returns its name when it did not quit.
    public func quit(_ item: InUseItem) async -> String? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map(item.appIDs.contains) ?? false }
        for app in apps { app.terminate() }
        for _ in 0..<40 where apps.contains(where: { !$0.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if apps.contains(where: { !$0.isTerminated }) { return item.appName }
        await scan()
        return nil
    }
}

/// One rule's items an app is using: what holds them, and a button to quit it.
struct InUseRow: View {
    let item: InUseItem
    let look: FindingGroup.Look
    let quit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            // Never selectable while in use: the checkbox column stays empty so names line up.
            Color.clear.frame(width: 15, height: 1)
            ItemRowLabel(
                symbol: look.symbol, color: look.color, title: look.title(item.name), subtitle: "\(item.appName) is using them",
                appIDs: item.appIDs)
            Spacer(minLength: 12)
            Button("Quit \(item.appName)", action: quit).secondaryActionStyle()
            Text(Format.bytes(item.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(
                width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 52)
    }
}
