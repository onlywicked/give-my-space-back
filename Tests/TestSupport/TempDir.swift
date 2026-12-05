package import Foundation

/// A temporary folder that is removed when the value is released.
package final class TempDir {
    package let url: URL

    package init() throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        url = base.appendingPathComponent("gmsb-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes a file at a relative path, creating parent folders. Returns its URL.
    @discardableResult
    package func write(_ relative: String, _ contents: String = "x", modified: Date? = nil) throws -> URL {
        let file = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file, atomically: true, encoding: .utf8)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path) }
        return file
    }

    @discardableResult
    package func mkdir(_ relative: String) throws -> URL {
        let dir = url.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    package func path(_ relative: String) -> URL { url.appendingPathComponent(relative) }
}

package func ruleYAML(id: String, category: String = "developer", find: String? = nil, extra: String = "") -> String {
    """
    id: \(id)
    name: Test rule \(id)
    version: 1
    category: \(category)
    description: A test rule.
    safety: safe
    find:
    \(find ?? "  directory: .next\n  next-to-any: [next.config.js]")
    \(extra)
    """
}
