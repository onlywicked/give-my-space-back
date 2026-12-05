import AppKit

/// Whether the app shows in the Dock. With "Hide Dock icon" on, it leaves the Dock once its last window closes and comes
/// back when one opens; the menu bar item is always there to open it.
@MainActor
public enum DockIcon {
    public static var hidesWhenClosed: Bool {
        get { UserDefaults.standard.bool(forKey: "hidesDockIcon") }
        set {
            UserDefaults.standard.set(newValue, forKey: "hidesDockIcon")
            update()
        }
    }

    /// Watches windows opening and closing, and sets the Dock icon for the windows open now. SwiftUI's close button
    /// hides its window instead of closing it, so a window going out of sight counts too, once it is gone.
    public static func start() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { update() }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { update(closing: closing) }
        }
        for name in [NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { update() } }
            }
        }
        update()
    }

    /// A window the person can switch to, like the main window, Settings or Doctor. The menu bar item's menu is not one.
    private static func isAppWindow(_ window: NSWindow) -> Bool {
        window.isVisible && window.canBecomeMain && !window.styleMask.contains(.nonactivatingPanel)
    }

    private static func update(closing: NSWindow? = nil) {
        let open = NSApp.windows.contains { $0 !== closing && isAppWindow($0) }
        let policy: NSApplication.ActivationPolicy = hidesWhenClosed && !open ? .accessory : .regular
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // Back in the Dock, macOS looks the icon up again and can show a generic one; the app's own icon is given instead.
        if policy == .regular { NSApp.applicationIconImage = NSImage(named: NSImage.applicationIconName) }
    }
}
