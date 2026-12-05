public import Foundation

/// Where removed items go. `.system` is the Trash in Finder; tests use `.folder` so a test run never touches it.
public struct Trash: Sendable {
    private let mover: @Sendable (URL) throws -> URL

    public init(mover: @escaping @Sendable (URL) throws -> URL) { self.mover = mover }

    /// Moves `url` to the Trash and returns where it went.
    public func move(_ url: URL) throws -> URL { try mover(url) }

    public static let system = Self { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }

    /// A trash in `folder`; each item gets its own subfolder so same-named items never collide.
    public static func folder(_ folder: URL) -> Self {
        Self { url in
            let slot = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
            let destination = slot.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }
}
