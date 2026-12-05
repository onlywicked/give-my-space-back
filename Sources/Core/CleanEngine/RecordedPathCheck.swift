import Foundation
import RuleFormat

/// `recorded-path-gone`: reads the path an item records about where it belongs, and says whether that path is gone.
enum RecordedPathCheck {
    /// True only when the item records a local path, as an absolute path or a `file://` URL, that no longer exists.
    /// Nothing recorded, a remote place, or a file that cannot be read is never called gone.
    static func isGone(_ item: URL, spec: RecordedPath) -> Bool {
        let file = spec.file.map { item.appendingPathComponent($0) } ?? item
        guard let path = recordedPath(in: file, keys: spec.jsonKeys) else { return false }
        return MissingPath.isGone(path)
    }

    /// The first key's value in the file's JSON object or, for JSON lines, in the first line that has one. Only the first
    /// 256 KB are read: a chat log can be large, and what it belongs to is written at its start.
    static func recordedPath(in file: URL, keys: [String]) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256 * 1024), !data.isEmpty else { return nil }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return path(in: object, keys: keys) }
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where keys.contains(where: { line.contains("\"\($0)\"") })
        {
            if let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                let path = path(in: object, keys: keys)
            {
                return path
            }
        }
        return nil
    }

    private static func path(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            guard let value = object[key] as? String else { continue }
            if value.hasPrefix("/") { return value }
            if let url = URL(string: value), url.isFileURL { return url.path }
        }
        return nil
    }
}

extension RecordedPathCheck {
    /// The latest date a JSON-lines file records under one of `keys`, read from its last 64 KB, newest line first. Nil
    /// when none is found, so the caller falls back to when the file changed.
    static func lastDate(in file: URL, keys: [String]) -> Date? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: end > 65_536 ? end - 65_536 : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            for key in keys {
                if let text = object[key] as? String, let date = withFraction.date(from: text) ?? plain.date(from: text) { return date }
            }
        }
        return nil
    }
}

/// Whether a path a tool recorded is gone for good, not just on a disk that is not plugged in.
enum MissingPath {
    static func isGone(_ path: String) -> Bool {
        guard !path.isEmpty, !FileManager.default.fileExists(atPath: path) else { return false }
        let parts = path.split(separator: "/")
        if parts.first == "Volumes", parts.count > 1 {
            return FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])")
        }
        return true
    }
}
