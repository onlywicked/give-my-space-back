/// Whether `gmsb remove` failed: unknown ids, nothing removed, or an item that could not be removed.
public enum RemoveExit {
    public static func failed(outcomes: [RemovalOutcome], unknownIDs: Set<String>) -> Bool {
        if !unknownIDs.isEmpty { return true }
        if !outcomes.isEmpty && outcomes.allSatisfy({ $0.status == .skipped }) { return true }
        return outcomes.contains { $0.reason?.hasPrefix("could not remove") == true }
    }
}
