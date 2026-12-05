import AppsFeature
import CleanEngine
import CleanFeature
import DesignSystem
import DiskMapFeature
import OptimizeFeature
import RulesFeature
public import SwiftUI

/// The window: the tab picker in the toolbar, the selected tab below.
public struct RootView: View {
    @Environment(AppState.self) private var app

    public init() {}

    public var body: some View {
        @Bindable var app = app
        content
            .id(app.tab)
            .transition(.opacity)
            .tabContent()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .windowTint(app.tab.tint)
            // The toolbar draws no background of its own, so the tab's tint runs behind the tab bar too.
            .toolbarBackground(.hidden, for: .windowToolbar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    TabSwitch(AppTab.allCases, selection: $app.tab) { $0.rawValue }
                        .fixedSize()
                }
            }
            .environment(\.removalMode, app.settings.removalMode)
            .environment(\.hasFullDiskAccess, app.hasFullDiskAccess)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await app.recheckDiskAccess() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch app.tab {
        case .clean: CleanView(model: app.clean, onOpenRule: openRule)
        case .aiTools: CleanView(model: app.ai, copy: .ai, onOpenRule: openRule)
        case .rules: RulesView(model: app.rules) { [app] in app.latestFindings }
        case .apps: AppsView(model: app.apps)
        case .diskMap:
            DiskMapView(model: app.diskMap) { [app] folder in
                app.clean.scope = folder
                app.tab = .clean
                if app.clean.phase == .ready { Task { await app.clean.scan() } }
            }
        case .optimize: OptimizeView(model: app.optimize)
        }
    }

    /// Shows one rule in the Rules tab.
    private func openRule(_ id: String) {
        app.rules.focus = id
        withAnimation(.smooth(duration: 0.3)) { app.tab = .rules }
    }
}
