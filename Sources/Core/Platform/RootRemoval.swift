/// Removing items only an administrator can change, through the admin helper's `remove` command. Clean, Apps and
/// startup items use it. The helper checks each item again as root: an allowed place, not a link, the same file as the
/// scan saw; a launch job is stopped before its file goes.
public enum RootRemoval {
    public struct Item: Sendable {
        /// Letters, digits, `-` and `_`: the helper's output is read word by word.
        public let id: String
        public let path: String
        public let identity: FileIdentity
        /// Delete, or move to the person's Trash and give it back to them.
        public let toTrash: Bool

        public init(id: String, path: String, identity: FileIdentity, toTrash: Bool) {
            self.id = id
            self.path = path
            self.identity = identity
            self.toTrash = toTrash
        }
    }

    public enum Result: Equatable, Sendable {
        /// Removed, and where it went in the Trash.
        case removed(String?)
        case changed
        /// Not a place the helper changes.
        case refused
        case failed
    }

    /// One helper command per item.
    public static func commands(for items: [Item]) -> [[String]] {
        items.map { item in
            ["remove", item.id, item.toTrash ? "trash" : "delete", "\(item.identity.device):\(item.identity.inode)", item.path]
        }
    }

    /// Each item's result from the helper's output. An item with no line did not finish.
    public static func results(output: String?) -> [String: Result] {
        guard let output else { return [:] }
        var results: [String: Result] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2 else { continue }
            switch parts[0] {
            case "OK": results[parts[1]] = .removed(parts.count == 3 ? parts[2] : nil)
            case "CHANGED": results[parts[1]] = .changed
            case "REFUSED": results[parts[1]] = .refused
            case "FAIL": results[parts[1]] = .failed
            default: continue
            }
        }
        return results
    }
}
