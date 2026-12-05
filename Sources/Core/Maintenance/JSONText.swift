import Foundation

/// Removes one member or element from JSON text without rewriting the rest, so a settings file keeps its order, layout
/// and comments-free formatting exactly as the person or the tool wrote it.
enum JSONText {
    enum Step: Equatable, Sendable {
        case key(String)
        case index(Int)
    }

    /// The text with the value at `path` removed, along with its key and one comma; nil when the path is not there or the
    /// text is not JSON.
    static func removing(_ path: [Step], from text: String) -> String? {
        var scanner = Scanner(bytes: Array(text.utf8))
        guard !path.isEmpty, let range = scanner.locate(path) else { return nil }
        var bytes = scanner.bytes
        bytes.removeSubrange(range)
        return String(bytes: bytes, encoding: .utf8)
    }

    /// Whether `edited` parses to exactly `original` with `path` removed: the check before anything is written.
    static func isExactly(original: String, minus path: [Step], edited: String) -> Bool {
        guard let before = parse(original), let after = parse(edited), let expected = removed(path, from: before) else { return false }
        return (expected as AnyObject).isEqual(after)
    }

    static func parse(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    private static func removed(_ path: [Step], from value: Any) -> Any? {
        guard let step = path.first else { return nil }
        let rest = Array(path.dropFirst())
        switch step {
        case .key(let key):
            guard var object = value as? [String: Any], let child = object[key] else { return nil }
            if rest.isEmpty {
                object[key] = nil
            } else {
                guard let inner = removed(rest, from: child) else { return nil }
                object[key] = inner
            }
            return object
        case .index(let index):
            guard var array = value as? [Any], array.indices.contains(index) else { return nil }
            if rest.isEmpty {
                array.remove(at: index)
            } else {
                guard let inner = removed(rest, from: array[index]) else { return nil }
                array[index] = inner
            }
            return array
        }
    }

    /// Walks the bytes of JSON text, tracking where each value starts and ends.
    private struct Scanner {
        let bytes: [UInt8]
        var position = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        /// The byte range to delete for the value at `path`.
        mutating func locate(_ path: [Step]) -> Range<Int>? {
            skipSpace()
            return locate(path[...])
        }

        private mutating func locate(_ path: ArraySlice<Step>) -> Range<Int>? {
            guard let step = path.first, position < bytes.count else { return nil }
            let open = position
            let isObject = bytes[position] == UInt8(ascii: "{")
            guard isObject || bytes[position] == UInt8(ascii: "[") else { return nil }
            position += 1
            // Each entry: where its key (or value, in an array) starts, and where its value ends.
            var entries: [(start: Int, end: Int, matches: Bool)] = []
            var count = 0
            skipSpace()
            while position < bytes.count, bytes[position] != UInt8(ascii: isObject ? "}" : "]") {
                let start = position
                var matches = false
                if isObject {
                    guard let key = readString() else { return nil }
                    skipSpace()
                    guard position < bytes.count, bytes[position] == UInt8(ascii: ":") else { return nil }
                    position += 1
                    skipSpace()
                    matches = step == .key(key)
                } else {
                    matches = step == .index(count)
                }
                if matches && path.count > 1 { return locate(path.dropFirst()) }
                guard skipValue() else { return nil }
                entries.append((start, position, matches))
                count += 1
                skipSpace()
                if position < bytes.count, bytes[position] == UInt8(ascii: ",") {
                    position += 1
                    skipSpace()
                }
            }
            guard position < bytes.count, let index = entries.firstIndex(where: \.matches) else { return nil }
            let close = position
            if entries.count == 1 { return (open + 1)..<close }
            if index + 1 < entries.count { return entries[index].start..<entries[index + 1].start }
            return entries[index - 1].end..<entries[index].end
        }

        private mutating func skipSpace() {
            while position < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) { position += 1 }
        }

        private mutating func readString() -> String? {
            guard position < bytes.count, bytes[position] == UInt8(ascii: "\"") else { return nil }
            let start = position
            position += 1
            while position < bytes.count {
                switch bytes[position] {
                case UInt8(ascii: "\\"): position += 2
                case UInt8(ascii: "\""):
                    position += 1
                    let raw = String(bytes: bytes[start..<position], encoding: .utf8) ?? ""
                    return (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: [.fragmentsAllowed])) as? String
                default: position += 1
                }
            }
            return nil
        }

        /// Moves past one value of any kind.
        private mutating func skipValue() -> Bool {
            guard position < bytes.count else { return false }
            switch bytes[position] {
            case UInt8(ascii: "\""): return readString() != nil
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                var depth = 0
                while position < bytes.count {
                    switch bytes[position] {
                    case UInt8(ascii: "\""):
                        guard readString() != nil else { return false }
                        continue
                    case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                    case UInt8(ascii: "}"), UInt8(ascii: "]"):
                        depth -= 1
                        if depth == 0 {
                            position += 1
                            return true
                        }
                    default: break
                    }
                    position += 1
                }
                return false
            default:
                let start = position
                while position < bytes.count, !",}] \t\r\n".utf8.contains(bytes[position]) { position += 1 }
                return position > start
            }
        }
    }
}
