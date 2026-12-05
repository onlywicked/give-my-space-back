public import Foundation

/// The processor architectures an executable runs on, read from its Mach-O header.
public enum MachO {
    public enum Architecture: Sendable { case arm64, intel, other }

    /// Nil when the file is not a Mach-O executable.
    public static func architectures(of executable: URL) -> Set<Architecture>? {
        guard let handle = try? FileHandle(forReadingFrom: executable) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4_096), head.count >= 8 else { return nil }
        let bytes = [UInt8](head)
        func big(_ at: Int) -> UInt32 { bytes[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        func little(_ at: Int) -> UInt32 { bytes[at..<at + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        func kind(_ cpu: UInt32) -> Architecture {
            switch cpu {
            case 0x0100_000C: .arm64
            case 0x0100_0007, 0x0000_0007: .intel
            default: .other
            }
        }
        switch big(0) {
        case 0xCAFE_BABE, 0xCAFE_BABF:
            // A universal binary: a count, then one entry per architecture (20 bytes, or 32 for the 64-bit form).
            let count = Int(big(4))
            let size = big(0) == 0xCAFE_BABE ? 20 : 32
            guard count > 0, count < 16, 8 + count * size <= bytes.count else { return nil }
            return Set((0..<count).map { kind(big(8 + $0 * size)) })
        default:
            guard [0xFEED_FACF, 0xFEED_FACE].contains(little(0)) else { return nil }
            return [kind(little(4))]
        }
    }

    /// An app's executable, from its Info.plist.
    public static func executable(ofApp bundle: URL) -> URL? {
        guard let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")),
            let name = info["CFBundleExecutable"] as? String
        else { return nil }
        return bundle.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
    }

    /// Runs only on Intel Macs' processors, so on Apple silicon it needs Rosetta.
    public static func isIntelOnly(app bundle: URL) -> Bool {
        guard let executable = executable(ofApp: bundle), let architectures = architectures(of: executable) else { return false }
        return architectures.contains(.intel) && !architectures.contains(.arm64)
    }
}
