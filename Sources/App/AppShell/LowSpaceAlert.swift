import DesignSystem
import DiskUsage
import Foundation
import UserNotifications

/// Checks the startup disk every 15 minutes and sends one notification each time it drops below the low-space line.
@MainActor
public final class LowSpaceAlert {
    private var watch = LowSpace.Watch()
    private var task: Task<Void, Never>?

    public init() {}

    public static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "warnWhenLow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "warnWhenLow") }
    }

    public func start() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
    }

    /// Asks once for permission to post notifications, when the person turns the warning on.
    public static func askPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func check() {
        let disk = DiskSpace.current()
        guard Self.isOn, watch.shouldWarn(free: disk.free, total: disk.total) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Macintosh HD is low on space"
        content.body = "\(Format.bytes(disk.free)) free. Clean can find space you don’t need."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-space", content: content, trigger: nil))
    }
}
