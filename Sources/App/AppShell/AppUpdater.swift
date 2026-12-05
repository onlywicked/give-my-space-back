public import Foundation
public import Observation
import Sparkle

/// The app's own updates, through Sparkle. It starts only in a release build whose Info.plist names the update feed and
/// the public key updates are signed with, so a development build, a test or a snapshot never checks.
@MainActor @Observable
public final class AppUpdater {
    private let controller: SPUStandardUpdaterController?

    public init(bundle: Bundle = .main) {
        let info = bundle.infoDictionary ?? [:]
        let configured =
            (info["SUFeedURL"] as? String).map { !$0.isEmpty } == true
            && (info["SUPublicEDKey"] as? String).map { !$0.isEmpty } == true
        controller = configured ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
        automaticallyChecks = controller?.updater.automaticallyChecksForUpdates ?? false
    }

    /// False in a build that cannot update itself.
    public var isAvailable: Bool { controller != nil }

    public var automaticallyChecks: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    public var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// Checks now and shows Sparkle's window with what it found.
    public func checkNow() { controller?.checkForUpdates(nil) }
}
