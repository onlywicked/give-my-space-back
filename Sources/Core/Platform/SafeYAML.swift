import Yams

/// Loads YAML like `Yams.load`, but refuses a document with a map key that is not plain text, like `[a]: 1`. Yams
/// force-unwraps every key as text and would stop the app on such a file; a rule, note or data file is a file anyone can
/// edit, so a mistake in one must be reported, never crash.
public enum SafeYAML {
    public struct KeyNotText: Error, CustomStringConvertible {
        public let line: Int?
        public var description: String { "a map key is not plain text" + (line.map { " on line \($0)" } ?? "") }
    }

    public static func load(yaml: String) throws -> Any? {
        guard let node = try Yams.compose(yaml: yaml) else { return nil }
        try check(node)
        return Constructor.default.any(from: node)
    }

    private static func check(_ node: Node) throws {
        switch node {
        case .mapping(let mapping):
            for (key, value) in mapping {
                guard case .scalar = key else { throw KeyNotText(line: key.mark?.line) }
                try check(value)
            }
        case .sequence(let sequence):
            for item in sequence { try check(item) }
        case .scalar, .alias:
            break
        }
    }
}
