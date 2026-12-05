import AppKit
import AppShell
import AppsFeature
import CleanFeature
import DesignSystem
import SwiftUI
import UserNotifications

@main
struct GiveMySpaceBackApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppState()

    var body: some Scene {
        Window("GiveMySpaceBack", id: "main") {
            RootView()
                .environment(app)
                .frame(minWidth: 900, minHeight: 640)
                .onAppear { delegate.attach(app) }
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            DoctorCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { app.updater.checkNow() }.disabled(!app.updater.isAvailable)
            }
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Clean") {
                Button("Scan") { Task { await app.clean.scan() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(app.clean.phase == .scanning)
            }
        }

        Window("Doctor", id: "doctor") {
            DoctorView().environment(app)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(app)
                .environment(\.hasFullDiskAccess, app.hasFullDiskAccess)
        }

        MenuBarExtra {
            MenuBarMenu().environment(app)
        } label: {
            MenuBarLabel(space: app.freeSpace)
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let lowSpace = LowSpaceAlert()
    private var app: AppState?
    private var trashWatcher: TrashWatcher?

    /// Starts what needs the app's state: watching the Trash for apps that leave data behind.
    func attach(_ app: AppState) {
        guard self.app == nil else { return }
        self.app = app
        let watcher = TrashWatcher(model: app.apps.trashed)
        watcher.start()
        trashWatcher = watcher
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        DockIcon.start()
        lowSpace.start()
        UNUserNotificationCenter.current().delegate = self
    }

    /// A click on a Trash notification opens the leftovers sheet; its other button stops asking about that app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let action = response.actionIdentifier
        let bundleID = content.userInfo["bundleID"] as? String
        guard content.categoryIdentifier == "trashed-app" else { return }
        await MainActor.run {
            guard let app = self.app else { return }
            if action == "mute", let bundleID {
                app.apps.trashed.mute(bundleID: bundleID)
                return
            }
            NSApp.activate()
            app.tab = .apps
            app.apps.section = .uninstall
            app.apps.trashed.showsSheet = true
        }
    }

    /// The app keeps running in the menu bar after its window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
