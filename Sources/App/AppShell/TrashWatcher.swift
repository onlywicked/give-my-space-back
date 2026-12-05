import AppInventory
public import AppsFeature
import DesignSystem
public import Foundation
import Platform
import UserNotifications

/// Watches the Trash and sends a notification when an app dragged there leaves data behind. Runs only with Full Disk
/// Access, since reading the Trash needs it; apps already in the Trash when it starts are listed but not announced.
@MainActor
public final class TrashWatcher {
    static let category = "trashed-app"
    static let muteAction = "mute"
    private let model: TrashedAppsModel
    private let folder: URL
    private var source: (any DispatchSourceFileSystemObject)?
    private var pending: Task<Void, Never>?

    public init(model: TrashedAppsModel, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.model = model
        self.folder = home.appendingPathComponent(".Trash", isDirectory: true)
    }

    public static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "notifyTrashedApps") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notifyTrashedApps") }
    }

    public func start() {
        guard source == nil, DiskAccess.probeFullDiskAccess() else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category, actions: [UNNotificationAction(identifier: Self.muteAction, title: "Don’t Ask Again")],
                intentIdentifiers: [])
        ])
        Task { await model.refresh() }
    }

    /// Waits for the Trash to settle (a drag can write several times), then announces each app new to the list.
    private func changed() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            let fresh = await model.refresh()
            guard Self.isOn else { return }
            for app in fresh { Self.announce(app) }
        }
    }

    private static func announce(_ app: TrashedApp) {
        let content = UNMutableNotificationContent()
        content.title = "\(app.name) left \(Format.bytes(app.bytes)) behind"
        content.body = "It is in the Trash, but its data is still on your Mac."
        content.categoryIdentifier = category
        content.userInfo = ["bundleID": app.bundleID]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "trashed-\(app.bundleID)", content: content, trigger: nil))
    }
}
