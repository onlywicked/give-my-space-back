public import Foundation

/// What a folder is, in plain words, and what removing it costs. Notes are open data in `notes/`, written for this
/// project and checked in CI like rules.
public struct FolderNote: Equatable, Sendable {
    public enum Removal: String, Sendable, CaseIterable {
        /// The app or tool makes it again when needed.
        case rebuilt
        /// Removing it resets the app: settings, sign-ins or local data go.
        case appReset = "app-reset"
        /// The person's own files: documents, photos, mail, backups.
        case personal
        /// A tool manages it; use the tool's own command, in `manage`.
        case managed
    }

    /// A path with `~` for the home folder and `*` for exactly one path segment.
    public let path: String
    public let title: String
    public let note: String
    public let removal: Removal
    public let manage: String?

    /// `manage` when it is a command to run, not an instruction like "Use the Apps tab": a command starts with a
    /// lowercase program name or a path.
    public var command: String? { Self.command(from: manage) }

    public static func command(from text: String?) -> String? {
        guard let first = text?.first, first.isLowercase || first == "/" else { return nil }
        return text
    }
    /// The segment `*` matched is a bundle id, so the folder belongs to that app.
    public let ownerFromName: Bool
    /// The title with the owning app's name, like "{name} caches".
    public var named: String?
    /// Every folder here is named for an app, so one with no installed app was left behind.
    public var onlyApps = false

    /// The title for a folder whose owner is known: with the app's name, or that the app is gone.
    public func title(owner: FolderOwner?) -> String {
        switch owner {
        case .app(let name): named.map { $0.replacingOccurrences(of: "{name}", with: name) } ?? title
        case .notInstalled(let name?): "Left by \(name), which is not installed"
        case .notInstalled(nil): "Left by an app that is not installed"
        case nil: title
        }
    }
    public let file: URL

    public init(path: String, title: String, note: String, removal: Removal, manage: String?, ownerFromName: Bool, file: URL) {
        self.path = path
        self.title = title
        self.note = note
        self.removal = removal
        self.manage = manage
        self.ownerFromName = ownerFromName
        self.file = file
    }
}

/// Finds the note for a path: the match with the most literal segments wins, so a note for `~/Library/Caches/Homebrew`
/// beats one for `~/Library/Caches/*`.
public struct FolderNotes: Sendable {
    public let notes: [FolderNote]
    private let home: URL

    public init(notes: [FolderNote], home: URL) {
        self.notes = notes
        self.home = home.standardizedFileURL
    }

    public func match(path: String) -> FolderNote? {
        let target = URL(fileURLWithPath: path).standardizedFileURL.pathComponents.map { $0.lowercased() }
        var best: (note: FolderNote, literals: Int)?
        for note in notes {
            let pattern = expand(note.path).pathComponents.map { $0.lowercased() }
            guard pattern.count == target.count else { continue }
            guard zip(pattern, target).allSatisfy({ $0 == "*" || $0 == $1 }) else { continue }
            let literals = pattern.filter { $0 != "*" }.count
            if literals > (best?.literals ?? -1) { best = (note, literals) }
        }
        return best?.note
    }

    /// The segment of `path` that the note's `*` matched, for owner lookup.
    public func wildcardSegment(of note: FolderNote, in path: String) -> String? {
        let pattern = expand(note.path).pathComponents
        let target = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard pattern.count == target.count, let index = pattern.firstIndex(of: "*") else { return nil }
        return target[index]
    }

    private func expand(_ raw: String) -> URL {
        if raw == "~" { return home }
        if raw.hasPrefix("~/") { return home.appendingPathComponent(String(raw.dropFirst(2))) }
        return URL(fileURLWithPath: raw)
    }
}
