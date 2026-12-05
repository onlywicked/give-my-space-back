public import Platform
public import SwiftUI

extension EnvironmentValues {
    /// How the person chose to remove things: to the Trash (default) or immediately.
    @Entry public var removalMode: RemovalMode = .delete
    /// Whether the app has Full Disk Access. Rechecked whenever the app becomes active.
    @Entry public var hasFullDiskAccess: Bool = true
}
