import Foundation

/// Local snapshots made by apps other than macOS, like backup apps: files deleted since one was taken keep using
/// space until that app removes it. Time Machine's and macOS's own are left out.
public enum OtherSnapshots {
    /// The id of each app with a snapshot, like `com.bombich.ccc`, from what `tmutil listlocalsnapshots /` prints: the
    /// start of a snapshot's name, up to its first part with a digit, like a date or an id.
    public static func makers(inList output: String) -> [String] {
        var found: [String] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let name = line.trimmingCharacters(in: .whitespaces)
            guard !name.hasPrefix("com.apple."), !name.contains(" ") else { continue }
            let parts = name.split(separator: ".").prefix { part in !part.isEmpty && !part.contains(where: \.isNumber) }
            guard parts.count >= 2 else { continue }
            let maker = parts.joined(separator: ".").lowercased()
            if !found.contains(maker) { found.append(maker) }
        }
        return found
    }

    /// What `tmutil listlocalsnapshots /` prints, or nil when it could not run within 5 seconds.
    public static func listLive() -> String? {
        guard let result = ProcessRunner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 5), result.status == 0 else {
            return nil
        }
        return result.output
    }
}
