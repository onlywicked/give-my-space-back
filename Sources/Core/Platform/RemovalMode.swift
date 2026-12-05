/// How an item goes: to the Trash (can be put back) or deleted at once.
public enum RemovalMode: String, Codable, Sendable, CaseIterable {
    case trash, delete
}
