import Foundation

/// Saved chats continued in newer files.
enum ChatProject {
    /// True when a newer, longer file of the same kind next to `file` starts with every byte of it, so removing it loses
    /// nothing the newer file does not hold.
    static func isContainedInNewer(_ file: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let mine = try? file.resourceValues(forKeys: keys), let size = mine.fileSize, size > 0,
            let date = mine.contentModificationDate
        else { return false }
        let siblings =
            (try? FileManager.default.contentsOfDirectory(
                at: file.deletingLastPathComponent(), includingPropertiesForKeys: Array(keys))) ?? []
        return siblings.contains { other in
            guard other.lastPathComponent != file.lastPathComponent, other.pathExtension == file.pathExtension,
                let values = try? other.resourceValues(forKeys: keys), values.isRegularFile == true,
                let otherSize = values.fileSize, otherSize > size,
                let otherDate = values.contentModificationDate, otherDate > date
            else { return false }
            return startsWith(other, file, length: size)
        }
    }

    /// Compares the first `length` bytes of two files, a megabyte at a time.
    private static func startsWith(_ longer: URL, _ shorter: URL, length: Int) -> Bool {
        guard let a = try? FileHandle(forReadingFrom: longer), let b = try? FileHandle(forReadingFrom: shorter) else { return false }
        defer {
            try? a.close()
            try? b.close()
        }
        var left = length
        while left > 0 {
            let count = min(left, 1 << 20)
            let same: Bool = autoreleasepool {
                guard let x = try? a.read(upToCount: count), let y = try? b.read(upToCount: count) else { return false }
                return x.count == count && x == y
            }
            guard same else { return false }
            left -= count
        }
        return true
    }
}
