import Foundation

/// Random inputs for fuzz tests, from a fixed seed so a failure can be run again. `GMSB_FUZZ` sets how many inputs each
/// test tries: a few hundred in the normal run, many thousands in a long one (`GMSB_FUZZ=50000 swift test --filter Fuzz`).
public struct Fuzz {
    private var state: UInt64

    public init(seed: UInt64 = 0x9E37_79B9_7F4A_7C15) { state = seed }

    public static var rounds: Int { ProcessInfo.processInfo.environment["GMSB_FUZZ"].flatMap(Int.init) ?? 300 }

    /// SplitMix64: fast, and the same numbers on every Mac.
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func int(_ range: Range<Int>) -> Int {
        guard !range.isEmpty else { return range.lowerBound }
        return range.lowerBound + Int(next() % UInt64(range.count))
    }

    public mutating func pick<T>(_ items: [T]) -> T { items[int(0..<items.count)] }

    public mutating func bool() -> Bool { next() & 1 == 0 }

    /// Pieces that often break parsers and path checks.
    public static let tricky = [
        "", " ", "\n", "\t", "\0", "/", "//", "..", "../", "./", "~", "~/", "*", "?", "\\", "'", "\"", ":", ": ", "- ", "#",
        "{", "}", "[", "]", "{id}", "{name}", "%user-folders/", "$HOME", "&", "|", ";", "`", "%", "%s", "%@", "\u{FEFF}", "é",
        "e\u{301}", "🧹", "\u{202E}", "Library", "Caches", "/Users", "/private/var", ".Trash", "com.apple.", "group.", "ABCDE12345.",
        "<?xml", "<plist>", "</dict>", "<key>", "{\"a\":", "null", "true", "-1", "0", "99999999999999999999", "1e309", "NaN",
        String(repeating: "a", count: 300), String(repeating: "/", count: 40), String(repeating: "../", count: 20),
    ]

    /// A string of random tricky pieces and letters.
    public mutating func string(maxPieces: Int = 12) -> String {
        (0..<int(0..<(maxPieces + 1))).map { _ in
            bool() ? pick(Self.tricky) : String(UnicodeScalar(UInt8(int(32..<127))))
        }.joined()
    }

    /// `text` with a few random edits: bytes flipped, removed, repeated or replaced by a tricky piece.
    public mutating func mutate(_ text: String) -> String {
        var bytes = Array(text.utf8)
        for _ in 0..<int(1..<6) {
            switch int(0..<5) {
            case 0 where !bytes.isEmpty: bytes[int(0..<bytes.count)] ^= UInt8(1 << int(0..<8))
            case 1 where !bytes.isEmpty:
                let start = int(0..<bytes.count)
                bytes.removeSubrange(start..<min(bytes.count, start + int(1..<40)))
            case 2 where !bytes.isEmpty:
                let start = int(0..<bytes.count)
                let piece = bytes[start..<min(bytes.count, start + int(1..<40))]
                bytes.insert(contentsOf: piece, at: int(0..<(bytes.count + 1)))
            default: bytes.insert(contentsOf: Array(pick(Self.tricky).utf8), at: int(0..<(bytes.count + 1)))
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// A path inside `base` made of random pieces, which may climb out of it with `..` or name odd places.
    public mutating func path(under base: String) -> String {
        base + "/" + (0..<int(1..<6)).map { _ in bool() ? pick(Self.tricky) : string(maxPieces: 3) }.joined(separator: "/")
    }
}

extension Fuzz: RandomNumberGenerator {}
