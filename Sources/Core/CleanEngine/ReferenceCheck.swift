import Foundation
import RuleFormat

/// `unless-referenced`: the names settings and project files give for what is still in use. Read once per rule.
struct ReferenceCheck {
    /// Nil when a required source gave no name: then what is in use is unknown, and nothing may be found.
    let names: Set<String>?
    let spec: References

    init(_ spec: References, matcher: Matcher) {
        self.spec = spec
        var names: Set<String> = []
        var projects: [URL]?
        for source in spec.sources {
            guard let regex = try? NSRegularExpression(pattern: source.pattern, options: .anchorsMatchLines) else {
                self.names = nil
                return
            }
            var files = source.files.flatMap { matcher.expandHome($0) }
            if !source.projectFiles.isEmpty {
                if projects == nil { projects = matcher.projects() }
                files += (projects ?? []).flatMap { project in source.projectFiles.map { project.appendingPathComponent($0) } }
            }
            let found = files.flatMap { Self.names(in: $0, regex: regex) }
            if source.required && found.isEmpty {
                self.names = nil
                return
            }
            names.formUnion(found)
        }
        self.names = names
    }

    /// The first group of every match in the opening megabyte of a file, trimmed.
    private static func names(in file: URL, regex: NSRegularExpression) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1 << 20) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            let name = text[range].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    /// True when no name matches the item, so nothing is using it.
    func isUnreferenced(_ item: URL) -> Bool {
        guard let names else { return false }
        let subject = spec.againstPath ? item.standardizedFileURL.path : item.lastPathComponent
        return !names.contains { name in
            let literal = Self.escaped(name)
            return spec.matches.contains { fnmatch($0.replacingOccurrences(of: "{ref}", with: literal), subject, 0) == 0 }
        }
    }

    /// A name with shell pattern characters escaped, so it only ever matches itself.
    private static func escaped(_ name: String) -> String {
        var out = ""
        for character in name {
            if "*?[]\\".contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }
}

extension Matcher {
    /// The git projects under the project roots.
    func projects() -> [URL] {
        var repos: [URL] = []
        var warnings: [String] = []
        for root in projectRoots where FileManager.default.fileExists(atPath: root.path) {
            findRepos(root, depth: 0, into: &repos, warnings: &warnings)
        }
        return repos
    }

    /// The existing places a `~/` pattern names.
    func expandHome(_ pattern: String) -> [URL] {
        var warnings: [String] = []
        return expand(pattern: pattern, warnings: &warnings)
    }
}
