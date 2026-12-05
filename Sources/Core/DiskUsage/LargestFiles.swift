public import Foundation
public import Platform

/// The largest files anywhere inside a folder, for Disk Map's Largest Files. Places macOS guards are never entered,
/// symlinks are never followed, and a file reached by more than one hard link counts once.
public enum LargestFiles {
    public static func find(
        in folder: URL, access: DiskAccess, limit: Int = 50, until deadline: Date = .distantFuture, stop: StopSignal? = nil
    )
        -> (files: [DiskItem], complete: Bool)
    {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .linkCountKey, .fileResourceIdentifierKey,
        ]
        guard !access.needsPermission(folder),
            let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return ([], false) }
        var largest: [DiskItem] = []
        var seenLinks = Set<String>()
        var complete = true
        // Each file's objects go right away: a walk can meet millions of files, and would otherwise hold all of them.
        // Each step says whether to go on.
        while autoreleasepool(invoking: { () -> Bool in
            guard let url = walker.nextObject() as? URL else { return false }
            if Date() > deadline || stop?.isStopped == true {
                complete = false
                return false
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return true }
            if values.isDirectory == true {
                if access.needsPermission(url) { walker.skipDescendants() }
                return true
            }
            guard values.isRegularFile == true, let bytes = values.totalFileAllocatedSize.map(Int64.init), bytes > 0 else { return true }
            if (values.linkCount ?? 1) > 1, let identity = values.fileResourceIdentifier {
                guard seenLinks.insert("\(identity)").inserted else { return true }
            }
            guard largest.count < limit || bytes > (largest.last?.bytes ?? 0) else { return true }
            let item = DiskItem(url: url, name: url.lastPathComponent, bytes: bytes, isFolder: false)
            let index = largest.firstIndex { $0.bytes < bytes } ?? largest.endIndex
            largest.insert(item, at: index)
            if largest.count > limit { largest.removeLast() }
            return true
        }) {}
        return (largest, complete)
    }
}
