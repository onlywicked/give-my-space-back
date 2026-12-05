import Foundation

/// Slots that concurrent work (like `DispatchQueue.concurrentPerform`) fills by index, guarded by a lock.
package final class LockedArray<Value>: @unchecked Sendable {
    private var storage: [Value]
    private let lock = NSLock()

    package init(_ values: [Value]) { storage = values }

    package func set(_ index: Int, _ value: Value) { lock.withLock { storage[index] = value } }
    package func append(_ value: Value) { lock.withLock { storage.append(value) } }
    package func removeAll(where shouldRemove: (Value) -> Bool) { lock.withLock { storage.removeAll(where: shouldRemove) } }

    package var values: [Value] { lock.withLock { storage } }
}
